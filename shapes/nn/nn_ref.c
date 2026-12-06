// nn_ref.c : see nn_ref.h. The math matches python/train.py (integer simulation) bit for bit.
#include "nn_ref.h"

void nn_preprocess(const int16_t raw[NN_SAMPLES][NN_AXES], int8_t xq[NN_IN_PAD])
{
    float mean[NN_AXES];
    for (int a = 0; a < NN_AXES; a++) {
        float s = 0;
        for (int t = 0; t < NN_SAMPLES; t++) s += raw[t][a];
        mean[a] = s / NN_SAMPLES;
    }
    // average every NN_DECIM samples, remove the mean, scale, round to int8
    for (int s = 0; s < NN_SAMPLES / NN_DECIM; s++) {
        for (int a = 0; a < NN_AXES; a++) {
            float v = 0;
            for (int d = 0; d < NN_DECIM; d++) v += raw[s * NN_DECIM + d][a] - mean[a];
            v = v / NN_DECIM * nn_in_scale[a];
            float h = v + 0.5f;                 // round: floor(v + 0.5), without the math library
            int q = (int)h;
            if ((float)q > h) q--;
            if (q > 127) q = 127;
            if (q < -127) q = -127;
            xq[s * NN_AXES + a] = (int8_t)q;
        }
    }
    for (int i = NN_IN; i < NN_IN_PAD; i++) xq[i] = 0;
}

void nn_post_hidden(int layer, const int32_t *dot, int8_t *out)
{
    const int32_t *b = nn_b + nn_boff[layer];
    for (int r = 0; r < nn_n_out[layer]; r++) {
        int32_t v = dot[r] + b[r];
        if (v < 0) v = 0;
        v >>= nn_shift[layer];
        if (v > 127) v = 127;
        out[r] = (int8_t)v;
    }
}

int nn_infer_cpu(const int8_t xq[NN_IN_PAD], int32_t scores[NN_OUT])
{
    int8_t bufa[128], bufb[128];
    int32_t dot[64];
    const int8_t *in = xq;
    int8_t *out = bufa;

    for (int l = 0; l < NN_LAYERS; l++) {
        int n_in = nn_n_in[l], n_out = nn_n_out[l];
        const int8_t *w = nn_w + nn_wbase[l] * 16;
        for (int r = 0; r < n_out; r++) {
            const int8_t *wr = w + r * n_in;
            int32_t acc = 0;
            for (int i = 0; i < n_in; i++) acc += wr[i] * in[i];
            dot[r] = acc;
        }
        if (l == NN_LAYERS - 1) {
            for (int r = 0; r < n_out; r++) scores[r] = dot[r] + nn_b[nn_boff[l] + r];
        } else {
            nn_post_hidden(l, dot, out);
            in = out;
            out = (out == bufa) ? bufb : bufa;
        }
    }
    int best = 0;
    for (int r = 1; r < NN_OUT; r++) if (scores[r] > scores[best]) best = r;
    return best;
}
