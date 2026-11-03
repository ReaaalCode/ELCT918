"""Independent numerical oracle and deterministic SV-vector generator.

The simplified Task-1 convention is IEEE-like FP4 with B1={3,1,0}; the
normal/subnormal values here follow Eq. (10). SNC follows Table 1's semantic
normal-mantissa conversion. E1M2 raw 0.10 is exact and maps to an internal
all-zero S1E3M2 payload with zero_out=False; it is not numeric zero.
"""
from __future__ import annotations

import math
import random
import struct
from pathlib import Path

E3M0, E2M1, E1M2 = 0, 1, 2
B1 = {E3M0: 3, E2M1: 1, E1M2: 0}
FMT_NAME = {E3M0: "E3M0", E2M1: "E2M1", E1M2: "E1M2"}
FP16_MIN_NORMAL = 0x0400
FP16_MAX_FINITE = 0x7BFF
VECTOR_SEED = 0x9185


def derive_c1(mantissa_bits: int) -> int:
    """Task-1 documented encoded-error convention, in 1/1024 units."""
    residual = sum(
        math.log2(1.0 + m / (1 << mantissa_bits)) - m / (1 << mantissa_bits)
        for m in range(1 << mantissa_bits)
    ) / (1 << mantissa_bits)
    return int(residual * (1 << 10))


C1 = {E3M0: derive_c1(0), E2M1: derive_c1(1), E1M2: derive_c1(2)}
assert C1 == {E3M0: 0, E2M1: 43, E1M2: 54}, C1


def signbit16(value: float) -> int:
    return 0x8000 if math.copysign(1.0, value) < 0 else 0


def fp16_to_float(bits: int) -> float:
    return struct.unpack(">e", int(bits & 0xFFFF).to_bytes(2, "big"))[0]


def float_to_fp16_ftz(value: float) -> int:
    """Python IEEE binary16 RNE followed by the Task-1 product FTZ policy."""
    sign = signbit16(value)
    try:
        bits = int.from_bytes(struct.pack(">e", value), "big")
    except OverflowError:
        return sign | 0x7C00
    return sign if ((bits >> 10) & 0x1F) == 0 else bits


def float_to_fp32_bits(value: float) -> int:
    sign = 0x80000000 if math.copysign(1.0, value) < 0 else 0
    try:
        return int.from_bytes(struct.pack(">f", value), "big")
    except OverflowError:
        return sign | 0x7F800000


def fp32_to_float(bits: int) -> float:
    return struct.unpack(">f", int(bits & 0xFFFFFFFF).to_bytes(4, "big"))[0]


def f4_to_float(bits: int, fmt: int) -> float:
    """Chosen IEEE-like FP4 codebook used by the exact baseline."""
    sign = -1.0 if bits & 8 else 1.0
    payload = bits & 7
    if fmt == E3M0:
        return sign * 0.0 if payload == 0 else sign * (2.0 ** (payload - 3))
    if fmt == E2M1:
        exponent, mantissa = payload >> 1, payload & 1
        if exponent == 0:
            return sign * (mantissa / 2.0)  # Eq. (10), B=1; retains signed zero
        return sign * (1.0 + mantissa / 2.0) * (2.0 ** (exponent - 1))
    exponent, mantissa = payload >> 2, payload & 3
    if exponent == 0:
        return sign * (mantissa / 2.0)  # (m/4)*2^(1-B), B=0; retains signed zero
    return sign * (1.0 + mantissa / 4.0) * 2.0


def fp4_to_fp16(bits: int, fmt: int) -> int:
    return float_to_fp16_ftz(f4_to_float(bits, fmt))


def snc(weight: int, fmt: int, stochastic_bit: int, enabled: bool = True) -> tuple[int, bool, bool]:
    """Return internal {E5,M2} delta, zero guard, and stochastic-use flag."""
    payload = weight & 7
    if not enabled:
        if fmt == E3M0:
            return payload << 2, payload == 0, False
        if fmt == E2M1:
            return ((payload >> 1) << 2) | ((payload & 1) << 1), payload == 0, False
        return ((payload >> 2) << 2) | (payload & 3), payload == 0, False
    if fmt == E3M0:
        return payload << 2, payload == 0, False
    if fmt == E2M1:
        if payload >> 1 == 0:
            return 0, payload == 0, False
        return ((payload >> 1) << 2) | ((payload & 1) << 1), False, False
    # E1M2, M2 Table 1: only 01 is randomized.
    if payload >> 2 == 0:
        mantissa = payload & 3
        if mantissa == 0:
            return 0, True, False
        if mantissa == 1:
            return 0, not bool(stochastic_bit), True
        if mantissa == 2:
            return 0, False, False
        return 2, False, False
    return ((payload >> 2) << 2) | (payload & 3), False, False


def lfsr_next(state: int) -> int:
    feedback = ((state >> 7) ^ (state >> 5) ^ (state >> 4) ^ (state >> 3)) & 1
    return ((state << 1) & 0xFF) | feedback


def approx_product(a: int, w: int, fmt: int, *, correction: bool, snc_enabled: bool, stochastic_bit: int) -> int | None:
    """Task-1 integer-add approximate product with explicit FP16 FTZ/range guard."""
    exponent = (a >> 10) & 31
    if exponent == 31:
        return None
    a_zero = (a & 0x7FFF) == 0 or exponent == 0
    delta, w_zero, _ = snc(w, fmt, stochastic_bit, snc_enabled)
    sign = ((a >> 15) ^ (w >> 3)) & 1
    if a_zero or w_zero:
        return 0
    t_range = (a & 0x7FFF) - (B1[fmt] << 10) + (C1[fmt] if correction else 0)
    product_range = t_range + (delta << 8)
    if product_range < FP16_MIN_NORMAL:
        return sign << 15
    if product_range > FP16_MAX_FINITE:
        return (sign << 15) | 0x7C00
    t_encoded = t_range & 0x7FFF
    magnitude = ((((t_encoded >> 8) + delta) & 0x7F) << 8) | (t_encoded & 0xFF)
    assert magnitude == product_range
    return (sign << 15) | magnitude


def exact_product_fp16(a: int, w: int, fmt: int) -> int | None:
    """Independent conventional FP16 product: RNE then Task-1 product FTZ."""
    exponent = (a >> 10) & 31
    if exponent == 31:
        return None
    sign = ((a >> 15) ^ (w >> 3)) & 1
    if exponent == 0:
        return sign << 15
    return float_to_fp16_ftz(fp16_to_float(a) * f4_to_float(w, fmt))


def fp32_add_reference(a: int, b: int) -> int:
    """Exact binary64 evaluation of two binary32 values, then binary32 RNE pack."""
    return float_to_fp32_bits(fp32_to_float(a) + fp32_to_float(b))


def _sv_hex(value: int, width: int) -> str:
    return f"{width}'h{value:0{(width + 3) // 4}x}"


def emit_sv_vectors(destination: Path) -> tuple[int, int, int, int, int]:
    """Generate SV test calls; all expected values originate in this file."""
    rng = random.Random(VECTOR_SEED)
    lines = ["// Generated by python/axcore_reference.py; do not hand-edit.", f"// Seed: 0x{VECTOR_SEED:x}", ""]
    decoder_cases = snc_cases = product_cases = f16_cases = f32_cases = 0

    for fmt in (E3M0, E2M1, E1M2):
        for weight in range(16):
            lines.append(f'check_decode("decode_{FMT_NAME[fmt]}_{weight:x}", 4\'h{weight:x}, 2\'d{fmt}, {_sv_hex(fp4_to_fp16(weight, fmt), 16)});')
            decoder_cases += 1
    for sign in (0, 1):
        for mantissa in range(4):
            weight = (sign << 3) | mantissa
            for stochastic_bit in (0, 1):
                delta, zero, used = snc(weight, E1M2, stochastic_bit, True)
                lines.append(f'check_snc("snc_E1M2_s{sign}_m{mantissa}_r{stochastic_bit}", 4\'h{weight:x}, 2\'d2, 1\'b{stochastic_bit}, 7\'h{delta:02x}, 1\'b{int(zero)}, 1\'b{int(used)});')
                snc_cases += 1

    # Testbench resets directly before this include; track accepted-request LFSR state.
    lfsr_state = 1
    for fmt in (E3M0, E2M1, E1M2):
        for weight in range(16):
            approx = approx_product(0x4000, weight, fmt, correction=False, snc_enabled=True, stochastic_bit=lfsr_state & 1)
            exact = exact_product_fp16(0x4000, weight, fmt)
            assert approx is not None and exact is not None
            lines.append(f'run_case("sweep_{FMT_NAME[fmt]}_{weight:x}", 16\'h4000, 4\'h{weight:x}, 2\'d{fmt}, 1\'b0, 1\'b1, 1\'b1, {_sv_hex(approx,16)}, {_sv_hex(float_to_fp32_bits(fp16_to_float(approx)),32)}, {_sv_hex(exact,16)}, {_sv_hex(float_to_fp32_bits(fp16_to_float(exact)),32)}, 1\'b0);')
            product_cases += 1
            lfsr_state = lfsr_next(lfsr_state)
    for index in range(96):
        fmt = index % 3
        a = (rng.randrange(2) << 15) | (rng.randrange(1, 31) << 10) | rng.randrange(1024)
        weight, correction, snc_enabled = rng.randrange(16), rng.randrange(2), rng.randrange(2)
        approx = approx_product(a, weight, fmt, correction=bool(correction), snc_enabled=bool(snc_enabled), stochastic_bit=lfsr_state & 1)
        exact = exact_product_fp16(a, weight, fmt)
        assert approx is not None and exact is not None
        lines.append(f'run_case("random_{index:03d}_{FMT_NAME[fmt]}", {_sv_hex(a,16)}, 4\'h{weight:x}, 2\'d{fmt}, 1\'b{correction}, 1\'b{snc_enabled}, 1\'b1, {_sv_hex(approx,16)}, {_sv_hex(float_to_fp32_bits(fp16_to_float(approx)),32)}, {_sv_hex(exact,16)}, {_sv_hex(float_to_fp32_bits(fp16_to_float(exact)),32)}, 1\'b0);')
        product_cases += 1
        lfsr_state = lfsr_next(lfsr_state)

    directed_f16 = [
        (0x3C00, 0x3C00), (0x7BFF, 0x3C00), (0x0400, 0x3800), (0x7BFF, 0x7BFF),
        (0x3C01, 0x3FFE),  # RNE carry from 1.111... to 10.000...
    ]
    for index, (a, b) in enumerate(directed_f16):
        lines.append(f'check_f16_mul("f16_directed_{index}", {_sv_hex(a,16)}, {_sv_hex(b,16)}, {_sv_hex(float_to_fp16_ftz(fp16_to_float(a)*fp16_to_float(b)),16)});')
        f16_cases += 1
    for index in range(96):
        a = (rng.randrange(2) << 15) | (rng.randrange(1, 31) << 10) | rng.randrange(1024)
        b = (rng.randrange(2) << 15) | (rng.randrange(1, 31) << 10) | rng.randrange(1024)
        lines.append(f'check_f16_mul("f16_random_{index:03d}", {_sv_hex(a,16)}, {_sv_hex(b,16)}, {_sv_hex(float_to_fp16_ftz(fp16_to_float(a)*fp16_to_float(b)),16)});')
        f16_cases += 1

    directed_f32 = [(0x3F800000, 0xBF800000), (0x3F800000, 0xBF000000), (0x3F800000, 0x26800000), (0x3F800000, 0x33800000), (0x3F800001, 0x33800000), (0x7F7FFFFF, 0x7F7FFFFF), (0x00800000, 0x80800000)]
    for index, (a, b) in enumerate(directed_f32):
        lines.append(f'check_f32("f32_directed_{index}", {_sv_hex(a,32)}, {_sv_hex(b,32)}, {_sv_hex(fp32_add_reference(a,b),32)});')
        f32_cases += 1
    for index in range(128):
        a = (rng.randrange(2) << 31) | (rng.randrange(1, 255) << 23) | rng.randrange(1 << 23)
        b = (rng.randrange(2) << 31) | (rng.randrange(1, 255) << 23) | rng.randrange(1 << 23)
        lines.append(f'check_f32("f32_random_{index:03d}", {_sv_hex(a,32)}, {_sv_hex(b,32)}, {_sv_hex(fp32_add_reference(a,b),32)});')
        f32_cases += 1
    destination.write_text("\n".join(lines) + "\n", encoding="ascii")
    return decoder_cases, snc_cases, product_cases, f16_cases, f32_cases


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    generated = root / "tb" / "generated_reference_cases.svh"
    counts = emit_sv_vectors(generated)
    print("Derived C1:", C1)
    print("Task-1 C1 convention: mean FP4 mantissa log residual, truncated in 1/1024 units.")
    print(f"Generated {generated} (decode={counts[0]}, snc={counts[1]}, products={counts[2]}, f16={counts[3]}, f32={counts[4]}, seed=0x{VECTOR_SEED:x})")
    for a, w, fmt in [(0x4000, 0x3, E2M1), (0x3E00, 0x3, E2M1), (0x3D00, 0x3, E2M1)]:
        approx = approx_product(a, w, fmt, correction=False, snc_enabled=False, stochastic_bit=1)
        exact = exact_product_fp16(a, w, fmt)
        print(f"a=0x{a:04x} w=0x{w:x}: approximate={fp16_to_float(approx):g} exact={fp16_to_float(exact):g}")
