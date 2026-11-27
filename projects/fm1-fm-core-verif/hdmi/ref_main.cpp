// Drives ref_top: pixel clock 74.25 MHz and audio clock 48 kHz on an exact rational timeline.
// Writes the 3 TMDS symbols per pixel (uint16 x3, little endian) to ref_stream.bin and the
// audio samples it fed in to ref_samples.txt ("n L R" per clk_audio rising edge).
#include <cstdio>
#include <cstdint>
#include <cmath>
#include <cstdlib>
#include "Vref_top.h"
#include "verilated.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    long frames = argc > 1 ? atol(argv[1]) : 3;
    Vref_top *t = new Vref_top;
    FILE *fs = fopen("ref_stream.bin", "wb"), *fa = fopen("ref_samples.txt", "w");
    // time unit = 1 / (2 * 74.25e6 * 48000) s: pixel half period 48000, audio half period 74,250,000
    const int64_t PH = 48000, AH = 74250000;
    int64_t tp = PH, ta = AH;          // next edge times
    int pix = 0, aud = 0, n = 0;
    t->clk_pixel = 0; t->clk_audio = 0; t->reset = 1; t->audio_l = 0; t->audio_r = 0;
    t->eval();
    long pixels = frames * 1650L * 750L, done = 0, resetcnt = 0;
    while (done < pixels + 4) {
        if (tp <= ta) {                 // pixel edge
            pix ^= 1; t->clk_pixel = pix; t->eval();
            if (pix) {
                if (++resetcnt == 3) t->reset = 0;
                if (resetcnt > 3) {
                    uint16_t s[3] = { (uint16_t)t->s0, (uint16_t)t->s1, (uint16_t)t->s2 };
                    fwrite(s, 2, 3, fs); done++;
                }
            }
            tp += PH;
        } else {                        // audio edge
            aud ^= 1; t->clk_audio = aud;
            if (aud) {
                int l = (int)lround(8000 * sin(2 * M_PI * 440.0 * n / 48000.0));
                int r = (int)lround(6000 * sin(2 * M_PI * 880.0 * n / 48000.0));
                t->audio_l = (uint16_t)l; t->audio_r = (uint16_t)r;
                fprintf(fa, "%d %d %d\n", n, l, r); n++;
            }
            t->eval();
            ta += AH;
        }
    }
    fclose(fs); fclose(fa);
    t->final(); delete t;
    return 0;
}
