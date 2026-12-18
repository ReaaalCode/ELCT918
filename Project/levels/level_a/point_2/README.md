# Level A, Point 2 — E2M1 Python reference

These vectors cover the first five assigned ImageNet validation images, `ILSVRC2012_val_00000001.JPEG` through `ILSVRC2012_val_00000005.JPEG`, and all five AlexNet convolution layers. `data/manifest.json` records image order, labels, kernel shapes, strides, padding, and output dimensions.

## Arithmetic the RTL should match

1. **Weights.** Quantize the pretrained convolution weights using one FP32 scale per output channel, `max(abs(weight)) / 6`. Round to the nearest E2M1 magnitude, choosing the lower magnitude at a tie. Codes `0–7` represent `0, 0.5, 1, 1.5, 2, 3, 4, 6`. Bit 3 carries the sign. Biases remain FP32.
2. **AxCore product.** Activation inputs are binary16. For nonzero operands, add the E2M1 weight delta to the unsigned activation encoding, subtract `1024` for exponent bias, and add `43` for mean compensation. The deltas for payloads `0–7` are `256 × [0, 0, 4, 6, 8, 10, 12, 14]`. Payload `1` is the E2M1 subnormal `0.5` and uses the zero delta after subnormal conversion. Sign is the XOR of the input signs. A zero operand gives positive zero. Magnitude underflow gives signed zero, and overflow gives signed infinity. E2M1 uses deterministic subnormal conversion.
3. **Reduction.** Widen each approximate product to FP32. Start at positive zero and add in input-channel, kernel-row, kernel-column order, with kernel column varying fastest. Round to FP32 after every addition. Zero padding supplies positive zero. Outputs may be computed in parallel while each output keeps this term order.
4. **Post-processing.** Multiply the accumulator by its channel scale and round to FP32. Add bias and round to FP32 separately. Apply ReLU, round to FP16 using round-to-nearest ties-to-even, and flush FP16 subnormals to zero. Conv1, Conv2, and Conv5 then apply 3 × 3 max pooling with stride 2 and no padding. The next convolution reads that post-processed tensor.

The reduction order and arithmetic boundaries above are the reference choices for this export. If the RTL uses a different reduction tree or fuses scale and bias, update the reference to match before using the files for bit-exact checks. Point 1 grouped products to estimate accuracy. These vectors use the ordered reduction defined here.

## Files

| File | Contents |
|---|---|
| `data/input_fp16_bits.npy` | First convolution input, `[image, channel, row, column]`, as little-endian `uint16` words. |
| `data/convN/weights_fp4.bin` | Packed weights in `[output_channel, input_channel, kernel_row, kernel_column]` order. The earlier weight occupies the low nibble. |
| `data/convN/scale_fp32_bits.npy` and `bias_fp32_bits.npy` | One little-endian `uint32` word per output channel, holding raw FP32 bits. |
| `data/convN/accumulator_fp32_bits.npy` | Raw accumulator words before scale and bias, in NCHW order. |
| `data/convN/conv_fp32_bits.npy` | Convolution output words after scale and bias, before ReLU, in NCHW order. |
| `data/convN/output_fp16_bits.npy` | Feature map after ReLU, FP16 conversion, and any pooling, in NCHW order. |

To inspect a floating-point array, use `np.load(path).view('<f4')` for FP32 or `.view('<f2')` for FP16. For verification, compare the stored unsigned words directly.

## Regenerate

From the repository root, with the preprocessed subset from `model/data.py` available, run the following command. The generator uses CUDA when available and accepts `--device cpu` for a CPU run.

```powershell
.venv\Scripts\python levels/level_a/point_2/reference_e2m1.py
```

Generated vectors are stored locally under `data/` in this folder and follow the repository's existing `data/` ignore rule.
