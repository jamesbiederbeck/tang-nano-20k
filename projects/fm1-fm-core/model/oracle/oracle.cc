// Oracle: drives the REAL msfa C++ (fetched by fetch_msfa.sh) on a vector file
// and prints results, one record per line.  The Python model must match it
// bit for bit.  Usage: oracle vectors.txt > results.txt
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include "synth.h"
#include "sin.h"
#include "exp2.h"
#include "freqlut.h"
#include "env.h"
#include "fm_op_kernel.h"
#include "fm_core.h"

extern int32_t exp2tab[];
extern int32_t sintab[];
extern int32_t lut[];

static FILE *vf;
static long rd() { long v; if (fscanf(vf, "%ld", &v) != 1) { fprintf(stderr, "short vector file\n"); exit(2); } return v; }
static void rdn(int32_t *p, int n) { for (int i = 0; i < n; i++) p[i] = (int32_t)rd(); }
static void pr(const char *tag, const int32_t *p, int n) {
  printf("%s", tag); for (int i = 0; i < n; i++) printf(" %d", p[i]); printf("\n");
}

int main(int argc, char **argv) {
  if (argc < 2) return 1;
  vf = fopen(argv[1], "r"); if (!vf) { perror("vectors"); return 1; }
  Sin::init(); Exp2::init(); Freqlut::init(44100.0); Env::init_sr(44100.0);
  char cmd[32];
  while (fscanf(vf, "%31s", cmd) == 1) {
    if (!strcmp(cmd, "TABLES")) {
      pr("SINTAB", sintab, SIN_N_SAMPLES << 1);
      pr("EXP2TAB", exp2tab, EXP2_N_SAMPLES << 1);
      pr("FREQLUT", lut, 1025);
    } else if (!strcmp(cmd, "SIN") || !strcmp(cmd, "EXP2") || !strcmp(cmd, "FREQ")) {
      int n = rd(); std::vector<int32_t> r(n);
      for (int i = 0; i < n; i++) {
        int32_t x = (int32_t)rd();
        r[i] = cmd[0] == 'S' ? Sin::lookup(x) : cmd[0] == 'E' ? Exp2::lookup(x) : Freqlut::lookup(x);
      }
      pr(cmd, r.data(), n);
    } else if (!strcmp(cmd, "PURE") || !strcmp(cmd, "NORM") || !strcmp(cmd, "FB")) {
      int32_t phase = rd(), freq = rd(), g1 = rd(), g2 = rd(); bool add = rd();
      int fbshift = 0; int32_t fb[2] = {0, 0}; int32_t in[N], out[N];
      if (cmd[0] == 'F') { fbshift = rd(); fb[0] = rd(); fb[1] = rd(); }
      if (cmd[0] == 'N') rdn(in, N);
      rdn(out, N);
      if (cmd[0] == 'P') FmOpKernel::compute_pure(out, phase, freq, g1, g2, add);
      else if (cmd[0] == 'N') FmOpKernel::compute(out, in, phase, freq, g1, g2, add);
      else FmOpKernel::compute_fb(out, phase, freq, g1, g2, fb, fbshift, add);
      pr(cmd, out, N);
      if (cmd[0] == 'F') pr("FBBUF", fb, 2);
    } else if (!strcmp(cmd, "ENV")) {
      int r[4], l[4];
      for (int i = 0; i < 4; i++) r[i] = rd();
      for (int i = 0; i < 4; i++) l[i] = rd();
      int ol = rd(), rs = rd(), nblocks = rd(), keyup = rd();
      Env e; e.init(r, l, ol, rs);
      std::vector<int32_t> res;
      for (int b = 0; b < nblocks; b++) {
        if (b == keyup) e.keydown(false);
        res.push_back(e.getsample());
      }
      pr("ENV", res.data(), nblocks);
    } else if (!strcmp(cmd, "RENDER")) {
      int alg = rd(), fbshift = rd(), nblocks = rd();
      FmOpParams p[6]; int32_t fb[2] = {0, 0};
      for (int op = 0; op < 6; op++) { p[op].level_in = 0; p[op].gain_out = rd(); p[op].freq = rd(); p[op].phase = rd(); }
      FmCore core;
      for (int b = 0; b < nblocks; b++) {
        for (int op = 0; op < 6; op++) p[op].level_in = (int32_t)rd();
        int32_t out[N]; memset(out, 0, sizeof out);
        core.render(out, p, alg, fb, fbshift);
        pr("RENDER", out, N);
      }
      int32_t st[14]; for (int op = 0; op < 6; op++) { st[op] = p[op].gain_out; st[6 + op] = p[op].phase; }
      st[12] = fb[0]; st[13] = fb[1];
      pr("RSTATE", st, 14);
    } else { fprintf(stderr, "bad cmd %s\n", cmd); return 2; }
  }
  return 0;
}
