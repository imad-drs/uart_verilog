// nn_ref.h : preprocessing + plain C int8 inference. Same code runs on the Zynq ARM and on the STM32.
#ifndef NN_REF_H
#define NN_REF_H
#include <stdint.h>
#include "weights.h"

// raw = 100 samples x 6 axes (ax, ay, az, gx, gy, gz) straight from the MPU6050
void nn_preprocess(const int16_t raw[NN_SAMPLES][NN_AXES], int8_t xq[NN_IN_PAD]);

// Runs the whole network on the CPU. Fills scores[NN_OUT], returns the winning class.
int nn_infer_cpu(const int8_t xq[NN_IN_PAD], int32_t scores[NN_OUT]);

// Bias + ReLU + shift for a hidden layer (also used after the FPGA computes the dot products)
void nn_post_hidden(int layer, const int32_t *dot, int8_t *out);
#endif
