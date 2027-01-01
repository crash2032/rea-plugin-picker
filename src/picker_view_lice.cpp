// Plugin Picker overlay for Windows and Linux. The same behaviour as picker_view.mm, drawn in software with LICE.
// The view knows nothing about REAPER: it reads a list written by the script and reports what the user did.
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#ifdef _WIN32
  #ifndef NOMINMAX
  #define NOMINMAX
  #endif
  #include <windows.h>
  #include <windowsx.h>
  #include <objidl.h>
  #include <algorithm>
  namespace Gdiplus { using std::min; using std::max; }
  #include <gdiplus.h>
#else
  #include "../WDL/swell/swell.h"
  #include <dlfcn.h>
  #include <time.h>
#endif
#undef min
#undef max
#if defined(__SSE2__) || defined(_M_X64)
  #include <emmintrin.h>
  #define PP_SSE2 1
#endif
#include <zlib.h>
#include "../WDL/lice/lice.h"
#include "../WDL/lice/lice_text.h"
#include "picker_view.h"

typedef std::string str;
typedef unsigned int px_t;
static const px_t kAccent = 0x3478f6;

static std::deque<str> g_events;
static void emit(const char *fmt, ...)
{
  char b[4096]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof(b), fmt, a); va_end(a);
  g_events.push_back(b);
}
static double now()
{
#ifdef _WIN32
  static LARGE_INTEGER f; LARGE_INTEGER t;
  if (!f.QuadPart) QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&t); return (double)t.QuadPart / f.QuadPart;
#else
  timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9;
#endif
}
#ifdef _WIN32
  #define KEYSTATE GetKeyState                                  // as it was when the message was sent
#else
  #define KEYSTATE GetAsyncKeyState
#endif
int PPKeyMods(LPARAM l)
{
#ifdef _WIN32
  return ((KEYSTATE(VK_CONTROL) & 0x8000) ? FCONTROL : 0) | ((KEYSTATE(VK_MENU) & 0x8000) ? FALT : 0) | ((KEYSTATE(VK_SHIFT) & 0x8000) ? FSHIFT : 0);
#else
  return (int)l & (FCONTROL | FALT | FSHIFT);
#endif
}
static bool shiftDown() { return (KEYSTATE(VK_SHIFT) & 0x8000) != 0; }
static bool ctrlDown() { return (KEYSTATE(VK_CONTROL) & 0x8000) != 0; }
static bool altDown() { return (KEYSTATE(VK_MENU) & 0x8000) != 0; }

// ------------------------------------------------------------------ text helpers
static std::vector<str> split(const str &s, char c)
{
  std::vector<str> t; size_t a = 0;
  for (;;) { size_t b = s.find(c, a); t.push_back(s.substr(a, b == str::npos ? str::npos : b - a)); if (b == str::npos) return t; a = b + 1; }
}
static str join(const std::vector<str> &v, const char *sep) { str o; for (size_t i = 0; i < v.size(); i++) { if (i) o += sep; o += v[i]; } return o; }
static bool has(const std::vector<str> &v, const str &s) { return std::find(v.begin(), v.end(), s) != v.end(); }
static size_t charLen(const str &s, size_t i) { size_t n = 1; while (i + n < s.size() && ((unsigned char)s[i + n] & 0xC0) == 0x80) n++; return n; }
static int codeAt(const str &s, size_t i)
{
  const unsigned char *p = (const unsigned char *)s.c_str() + i;
  if (p[0] < 0x80) return p[0];
  if (p[0] < 0xE0) return (p[0] & 31) << 6 | (p[1] & 63);
  if (p[0] < 0xF0) return (p[0] & 15) << 12 | (p[1] & 63) << 6 | (p[2] & 63);
  return (p[0] & 7) << 18 | (p[1] & 63) << 12 | (p[2] & 63) << 6 | (p[3] & 63);
}
static void addCode(str &o, int c)
{
  if (c < 0x80) o += (char)c;
  else if (c < 0x800) { o += (char)(0xC0 | c >> 6); o += (char)(0x80 | (c & 63)); }
  else if (c < 0x10000) { o += (char)(0xE0 | c >> 12); o += (char)(0x80 | (c >> 6 & 63)); o += (char)(0x80 | (c & 63)); }
  else { o += (char)(0xF0 | c >> 18); o += (char)(0x80 | (c >> 12 & 63)); o += (char)(0x80 | (c >> 6 & 63)); o += (char)(0x80 | (c & 63)); }
}
static str lower(const str &s)
{
  str o;
  for (size_t i = 0; i < s.size(); i += charLen(s, i)) {
    int c = codeAt(s, i);
    if ((c >= 'A' && c <= 'Z') || (c >= 0x410 && c <= 0x42F) || (c >= 0xC0 && c <= 0xDE && c != 0xD7)) c += 32;
    else if (c >= 0x400 && c <= 0x40F) c += 80;
    else if (c == 0x490) c = 0x491;
    addCode(o, c);
  }
  return o;
}
// letters typed on a Ukrainian layout are also tried as the Latin keys in the same place
static str latinKeys(const str &s)
{
  static std::map<int, char> m;
  if (m.empty()) {
    const str a = "йцукенгшщзхїфівапролджєячсмитьбюыэъ"; const char *b = "qwertyuiop[]asdfghjkl;'zxcvbnm,.s']";
    for (size_t i = 0, k = 0; i < a.size(); i += charLen(a, i), k++) m[codeAt(a, i)] = b[k];
  }
  str o;
  for (size_t i = 0; i < s.size(); i += charLen(s, i)) { const int c = codeAt(s, i); auto f = m.find(c); if (f != m.end()) o += f->second; else addCode(o, c); }
  return o;
}
#ifdef _WIN32
static std::wstring wide(const char *s) { int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, 0, 0); std::wstring w(n ? n - 1 : 0, 0); if (n > 1) MultiByteToWideChar(CP_UTF8, 0, s, -1, &w[0], n); return w; }
#endif
static FILE *openFile(const char *p, const char *mode)
{
#ifdef _WIN32
  return _wfopen(wide(p).c_str(), wide(mode).c_str());
#else
  return fopen(p, mode);
#endif
}

// ------------------------------------------------------------------ pictures
struct Pic { int w = 0, h = 0, pad = 0; std::vector<px_t> d;         // 0xAARRGGBB, colour not multiplied by alpha
  std::vector<int> from, to;                                    // for each row: the solid stretch in it, which is only copied
  void solid() { from.assign(h, 0); to.assign(h, 0); for (int y = 0; y < h; y++) { const px_t *r = &d[(size_t)y * w]; int a = w / 2, b = a; if (r[a] >> 24 == 255) { while (a > 0 && r[a - 1] >> 24 == 255) a--; while (b < w && r[b] >> 24 == 255) b++; } from[y] = a; to[y] = b; } }
};
typedef std::shared_ptr<Pic> PicP;

// Area average when shrinking, straight interpolation when enlarging.
static PicP resample(const px_t *s, int sw, int sh, int span, double x0, double y0, double w0, double h0, int w, int h)
{
  PicP o = std::make_shared<Pic>(); o->w = w; o->h = h; o->d.resize((size_t)w * h);
  struct Tap { int i; std::vector<float> k; };
  auto taps = [](double from, double len, int src, int dst) {
    std::vector<Tap> t(dst);
    const double step = len / dst, r = std::max(1., step);
    for (int i = 0; i < dst; i++) {
      const double c = from + (i + .5) * step - .5;
      const int a = std::max(0, std::min(src - 1, (int)ceil(c - r))), b = std::max(a, std::min(src - 1, (int)floor(c + r)));
      t[i].i = a; double sum = 0;
      for (int k = a; k <= b; k++) { const double v = std::max(0., 1 - fabs(k - c) / r); t[i].k.push_back((float)v); sum += v; }
      if (sum <= 0) { t[i].k.assign(1, 1.f); sum = 1; }
      for (float &v : t[i].k) v = (float)(v / sum);
    }
    return t;
  };
  const std::vector<Tap> tx = taps(x0, w0, sw, w), ty = taps(y0, h0, sh, h);
  const int ya = ty[0].i, yb = ty[h - 1].i + (int)ty[h - 1].k.size();
  std::vector<float> row((size_t)(yb - ya) * w * 3);
  for (int y = ya; y < yb; y++) {
    const px_t *in = s + (size_t)y * span; float *out = &row[(size_t)(y - ya) * w * 3];
    for (int x = 0; x < w; x++, out += 3) {
      float r = 0, g = 0, b = 0; const Tap &t = tx[x];
      for (size_t k = 0; k < t.k.size(); k++) { const px_t c = in[t.i + k]; const float v = t.k[k]; r += (c >> 16 & 255) * v; g += (c >> 8 & 255) * v; b += (c & 255) * v; }
      out[0] = r; out[1] = g; out[2] = b;
    }
  }
  std::vector<float> acc((size_t)w * 3);
  for (int y = 0; y < h; y++) {
    std::fill(acc.begin(), acc.end(), 0.f);
    for (size_t k = 0; k < ty[y].k.size(); k++) { const float v = ty[y].k[k], *in = &row[(size_t)(ty[y].i - ya + k) * w * 3]; for (int x = 0; x < w * 3; x++) acc[x] += in[x] * v; }
    px_t *out = &o->d[(size_t)y * w];
    for (int x = 0; x < w; x++) out[x] = 0xFF000000u | (px_t)(acc[x * 3] + .5f) << 16 | (px_t)(acc[x * 3 + 1] + .5f) << 8 | (px_t)(acc[x * 3 + 2] + .5f);
  }
  return o;
}
static PicP decode(const str &path, int maxw, double cut)           // cut: share of the height left out at the top
{
  std::vector<unsigned char> f;
  FILE *fp = openFile(path.c_str(), "rb");
  if (!fp) return nullptr;
  fseek(fp, 0, SEEK_END); const long n = ftell(fp); fseek(fp, 0, SEEK_SET);
  if (n > 0) { f.resize(n); if (fread(f.data(), 1, n, fp) != (size_t)n) f.clear(); }
  fclose(fp);
  if (f.empty()) return nullptr;
  LICE_IBitmap *b = LICE_LoadPNGFromMemory(f.data(), (int)f.size(), nullptr);
  if (!b) return nullptr;
  const int w = b->getWidth(), h = b->getHeight(), top = (int)(h * cut);
  PicP o;
  if (w > 0 && h - top > 0) {
    const int ow = std::min(w, maxw), oh = std::max(1, (int)((double)(h - top) * ow / w + .5));
    o = resample((const px_t *)b->getBits(), w, h, b->getRowSpan(), 0, top, w, h - top, ow, oh);
  }
  delete b;
  return o;
}
static double cover(double x, double y, double w, double h, double r)     // how much of the pixel at x,y lies in a rounded rectangle
{
  const double qx = fabs(x - w / 2) - w / 2 + r, qy = fabs(y - h / 2) - h / 2 + r;
  const double d = hypot(std::max(qx, 0.), std::max(qy, 0.)) + std::min(std::max(qx, qy), 0.) - r;
  return std::max(0., std::min(1., .5 - d));
}
// A finished tile: picture (or a plain card) with round corners, a hairline and its shadow.
static PicP bake(const PicP &src, int w, int h, double S, double strength, double sigma)
{
  const int pad = (int)ceil(sigma * 2.6), W = w + 2 * pad, H = h + 2 * pad;
  PicP in; if (src) in = resample(src->d.data(), src->w, src->h, src->w, 0, 0, src->w, src->h, w, h);
  PicP o = std::make_shared<Pic>(); o->w = W; o->h = H; o->pad = pad; o->d.resize((size_t)W * H);
  const double r = 6 * S, dy = 5 * S, q = 1 / (sigma * sqrt(2.));
  std::vector<double> sx(W), sy(H);
  for (int x = 0; x < W; x++) sx[x] = .5 * (erf((x + .5 - pad) * q) - erf((x + .5 - pad - w) * q));
  for (int y = 0; y < H; y++) sy[y] = .5 * (erf((y + .5 - pad - dy) * q) - erf((y + .5 - pad - dy - h) * q));
  for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
    const double sh = strength * sx[x] * sy[y];
    const int ix = x - pad, iy = y - pad;
    double a = 0, cr = 0, cg = 0, cb = 0;
    if (ix >= 0 && iy >= 0 && ix < w && iy < h) {
      const bool edge = ix < r + 1 && iy < r + 1, e2 = ix >= w - r - 1 && iy < r + 1, e3 = ix < r + 1 && iy >= h - r - 1, e4 = ix >= w - r - 1 && iy >= h - r - 1;
      const bool corner = edge || e2 || e3 || e4;
      a = corner ? cover(ix + .5, iy + .5, w, h, r) : 1;
      const px_t c = in ? in->d[(size_t)iy * w + ix] : 0x30343c;
      cr = c >> 16 & 255; cg = c >> 8 & 255; cb = c & 255;
      const double line = std::max(.6, .5 * S);
      double inner = corner ? cover(ix + .5 - line, iy + .5 - line, w - 2 * line, h - 2 * line, r - line) : (ix >= line && iy >= line && ix < w - line && iy < h - line) ? 1 : 0;
      const double k = (1 - inner) * .16;
      cr += (255 - cr) * k; cg += (255 - cg) * k; cb += (255 - cb) * k;
    }
    const double A = a + sh * (1 - a);
    if (A <= .002) { o->d[(size_t)y * W + x] = 0; continue; }
    const double m = a / A;
    o->d[(size_t)y * W + x] = (px_t)(A * 255 + .5) << 24 | (px_t)(cr * m + .5) << 16 | (px_t)(cg * m + .5) << 8 | (px_t)(cb * m + .5);
  }
  o->solid();
  return o;
}

// ------------------------------------------------------------------ drawing on the frame
struct Frame { px_t *d; int w, h, span, y0 = 0, y1 = 0; };              // span may be negative (bottom-up); y0, y1: the rows to draw
static inline px_t mix(px_t dst, px_t src, unsigned a)          // a: 0..256
{
  const px_t rb = dst & 0xFF00FF, g = dst & 0x00FF00;
  return ((rb + ((((src & 0xFF00FF) - rb) * a) >> 8)) & 0xFF00FF) | ((g + ((((src & 0x00FF00) - g) * a) >> 8)) & 0x00FF00);
}
// one row: s over d, everything also multiplied by A (0..256)
static void blend(px_t *d, const px_t *s, int n, unsigned A)
{
  int i = 0;
#ifdef PP_SSE2
  const __m128i zero = _mm_setzero_si128(), all = _mm_set1_epi16((short)A), full = _mm_set1_epi16(256), rgb = _mm_set1_epi32(0xFFFFFF);
  for (; i + 4 <= n; i += 4) {
    const __m128i c = _mm_loadu_si128((const __m128i *)(s + i)), al = _mm_srli_epi32(c, 24);
    if (_mm_movemask_epi8(_mm_cmpeq_epi32(al, zero)) == 0xFFFF) continue;
    const __m128i e = _mm_loadu_si128((const __m128i *)(d + i));
    __m128i a = _mm_add_epi32(al, _mm_srli_epi32(al, 7));       // 0..256
    a = _mm_or_si128(a, _mm_slli_epi32(a, 16));
    if (A < 256) a = _mm_srli_epi16(_mm_mullo_epi16(a, all), 8);
    const __m128i a0 = _mm_unpacklo_epi32(a, a), a1 = _mm_unpackhi_epi32(a, a);
    const __m128i lo = _mm_add_epi16(_mm_mullo_epi16(_mm_unpacklo_epi8(c, zero), a0), _mm_mullo_epi16(_mm_unpacklo_epi8(e, zero), _mm_sub_epi16(full, a0)));
    const __m128i hi = _mm_add_epi16(_mm_mullo_epi16(_mm_unpackhi_epi8(c, zero), a1), _mm_mullo_epi16(_mm_unpackhi_epi8(e, zero), _mm_sub_epi16(full, a1)));
    _mm_storeu_si128((__m128i *)(d + i), _mm_and_si128(_mm_packus_epi16(_mm_srli_epi16(lo, 8), _mm_srli_epi16(hi, 8)), rgb));
  }
#endif
  for (; i < n; i++) { unsigned a = s[i] >> 24; if (!a) continue; a = ((a + (a >> 7)) * A) >> 8; d[i] = mix(d[i], s[i], a); }
}
// d = a + (b - a) * k / 256
static void lerpRow(px_t *d, const px_t *a, const px_t *b, int n, unsigned k)
{
  int i = 0;
#ifdef PP_SSE2
  const __m128i zero = _mm_setzero_si128(), kb = _mm_set1_epi16((short)k), ka = _mm_set1_epi16((short)(256 - k));
  for (; i + 4 <= n; i += 4) {
    const __m128i p = _mm_loadu_si128((const __m128i *)(a + i)), q = _mm_loadu_si128((const __m128i *)(b + i));
    const __m128i lo = _mm_add_epi16(_mm_mullo_epi16(_mm_unpacklo_epi8(p, zero), ka), _mm_mullo_epi16(_mm_unpacklo_epi8(q, zero), kb));
    const __m128i hi = _mm_add_epi16(_mm_mullo_epi16(_mm_unpackhi_epi8(p, zero), ka), _mm_mullo_epi16(_mm_unpackhi_epi8(q, zero), kb));
    _mm_storeu_si128((__m128i *)(d + i), _mm_packus_epi16(_mm_srli_epi16(lo, 8), _mm_srli_epi16(hi, 8)));
  }
#endif
  for (; i < n; i++) { const px_t p = a[i], q = b[i]; d[i] = (mix(p, q, k) & 0xFFFFFF) | (((p >> 24) * (256 - k) + (q >> 24) * k) >> 8) << 24; }
}
static void put(const Frame &f, const Pic &p, int x, int y, double alpha)
{
  const unsigned A = (unsigned)(std::max(0., std::min(1., alpha)) * 256 + .5);
  const int x0 = std::max(0, -x), x1 = std::min(p.w, f.w - x), y0 = std::max(0, f.y0 - y), y1 = std::min(p.h, f.y1 - y);
  if (!A || x0 >= x1) return;
  const bool copy = A == 256 && !p.from.empty();
  for (int j = y0; j < y1; j++) {
    const px_t *s = &p.d[(size_t)j * p.w]; px_t *d = f.d + (ptrdiff_t)(y + j) * f.span + x;
    const int a = copy ? std::min(x1, std::max(x0, p.from[j])) : x1, b = copy ? std::max(a, std::min(x1, p.to[j])) : x1;
    blend(d + x0, s + x0, a - x0, A);
    if (b > a) memcpy(d + a, s + a, (size_t)(b - a) * 4);
    if (x1 > b) blend(d + b, s + b, x1 - b, A);
  }
}
static void putScaled(const Frame &f, const Pic &p, double x, double y, double w, double h, double alpha)
{
  const double A = std::max(0., std::min(1., alpha));
  const int x0 = std::max(0, (int)floor(x)), x1 = std::min(f.w, (int)ceil(x + w)), y0 = std::max(f.y0, (int)floor(y)), y1 = std::min(f.y1, (int)ceil(y + h));
  if (A <= 0 || w < 1 || h < 1 || x0 >= x1 || y0 >= y1) return;
  const int ux = (int)(p.w * 65536. / w), uy = (int)(p.h * 65536. / h), n = x1 - x0;
  const unsigned A8 = (unsigned)(A * 256 + .5);
  static thread_local std::vector<px_t> row, line; static thread_local std::vector<int> at;
  row.resize(p.w + 1); line.resize(n); at.resize(n);
  int u = (int)((x0 + .5 - x) * ux) - 32768;
  for (int i = 0; i < n; i++, u += ux) at[i] = std::max(0, std::min((p.w - 1) << 16, u));
  const int c0 = at[0] >> 16, c1 = std::min(p.w, (at[n - 1] >> 16) + 2);       // the columns that are needed
  for (int j = y0; j < y1; j++) {
    int v = (int)((j + .5 - y) * uy) - 32768; v = std::max(0, std::min((p.h - 1) << 16, v));
    const int vy = v >> 16; const unsigned fy = v >> 8 & 255;
    lerpRow(&row[c0], &p.d[(size_t)vy * p.w + c0], &p.d[(size_t)std::min(p.h - 1, vy + 1) * p.w + c0], c1 - c0, fy);        // down first, then across
    row[c1] = row[c1 - 1];
    for (int i = 0; i < n; i++) {
      const int c = at[i], k = c >> 16; const int fx = c >> 8 & 255;
#ifdef PP_SSE2
      const __m128i two = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)&row[k]), _mm_setzero_si128());
      const __m128i m = _mm_mullo_epi16(two, _mm_set_epi16(fx, fx, fx, fx, 256 - fx, 256 - fx, 256 - fx, 256 - fx));
      const __m128i t = _mm_srli_epi16(_mm_add_epi16(m, _mm_srli_si128(m, 8)), 8);
      line[i] = (px_t)_mm_cvtsi128_si32(_mm_packus_epi16(t, t));
#else
      const px_t a = row[k], b = row[k + 1]; const unsigned wa = 256 - fx;
      line[i] = ((((a & 0xFF00FF) * wa + (b & 0xFF00FF) * fx) >> 8) & 0xFF00FF) | (((a >> 8 & 0xFF00FF) * wa + (b >> 8 & 0xFF00FF) * fx) & 0xFF00FF00);
#endif
    }
    blend(f.d + (ptrdiff_t)j * f.span + x0, line.data(), n, A8);
  }
}
// line > 0: a frame of that width drawn inwards, otherwise filled
static void roundRect(const Frame &f, double x, double y, double w, double h, double r, double line, px_t col, double alpha)
{
  if (alpha <= 0 || w < 2 || h < 2) return;
  const int x0 = std::max(0, (int)floor(x)), x1 = std::min(f.w, (int)ceil(x + w)), y0 = std::max(f.y0, (int)floor(y)), y1 = std::min(f.y1, (int)ceil(y + h));
  const double m = std::max(r, line) + 2;
  for (int j = y0; j < y1; j++) {
    px_t *d = f.d + (ptrdiff_t)j * f.span; const double v = j + .5 - y; const bool midY = v > m && v < h - m;
    if (line <= 0 && midY) {                                    // a plain row: only the ends need care
      const int a = std::min(x1, std::max(x0, (int)ceil(x + .5))), b = std::max(a, std::min(x1, (int)floor(x + w - .5))); const unsigned k = (unsigned)(alpha * 256 + .5);
      for (int i = x0; i < x1; i++) { if (i == a) { if (k >= 256) std::fill(d + a, d + b, col & 0xFFFFFF); else for (; i < b; i++) d[i] = mix(d[i], col, k); i = b; if (i >= x1) break; } const double c = cover(i + .5 - x, v, w, h, r); if (c > 0) d[i] = mix(d[i], col, (unsigned)(c * alpha * 256 + .5)); }
      continue;
    }
    for (int i = x0; i < x1; i++) {
      const double u = i + .5 - x;
      if (line > 0 && midY && u > m && u < w - m) { i = (int)(x + w - m); continue; }
      double c = midY && u > 1 && u < w - 1 ? 1 : cover(u, v, w, h, r);
      if (line > 0) c -= cover(u - line, v - line, w - 2 * line, h - 2 * line, std::max(0., r - line));
      if (c > 0) d[i] = mix(d[i], col, (unsigned)(c * alpha * 256 + .5));
    }
  }
}

// ------------------------------------------------------------------ data
struct Spring {
  double v = 0, vel = 0, to = 0;
  void set(double x) { v = to = x; vel = 0; }
  bool step(double dt, double w, double eps)                    // critically damped, exact for the step; false when it has arrived
  {
    if (v == to && vel == 0) return false;
    const double d = v - to, b = vel + w * d, e = exp(-w * dt), n = (d + b * dt) * e;
    vel = (b - w * (d + b * dt)) * e; v = to + n;
    if (fabs(n) < eps && fabs(vel) < eps * 30) { v = to; vel = 0; }
    return true;
  }
};
struct Item {
  str uid, name, vendor, small, big, lname, search; std::vector<str> cats;
  bool inst = false, has = false, fav = false, hidden = false, on = false;
  int ver = 0, uses = 0, order = 0; double w = 0, h = 0, last = 0;
  double fx = 0, fy = 0, fw = 0, fh = 0;                        // place in the layout
  Spring x, y, s, a, ring;                                      // centre, scale, opacity, highlight
  bool shown = false; int z = 0; double stiff = 13.8;
  PicP src, tile, hero, under; int tw = 0, th = 0; double underW = 0; bool asked = false, baking = false;
  double aspect(double crop) const { if (!has || w <= 0 || h <= 0) return 1.45; double k = h - crop; if (k < h * .5) k = h; return std::max(.4, std::min(4.5, w / k)); }
  double cut(double crop) const { return h > 0 && crop < h * .5 ? crop / h : 0; }
};
typedef std::shared_ptr<Item> ItemP;
struct Data {
  std::vector<ItemP> items; std::map<str, str> opt; std::vector<str> inst, fx, allInst, allFx, dirs; px_t dirColor = 0xFFFFFF;
  double num(const char *k) const { auto i = opt.find(k); return i == opt.end() ? 0 : atof(i->second.c_str()); }
  str text(const char *k) const { auto i = opt.find(k); return i == opt.end() ? str() : i->second; }
  px_t color(const str &k) const { return std::find(dirs.begin(), dirs.end(), k) != dirs.end() ? dirColor : 0xFFFFFF; }      // folders can have their own
  bool offers(const str &k) const                              // there is such a name below the plugins
  {
    if (k == "all") return num("noall") == 0;
    if (k == "fav" || k == "recent" || k == "hidden") { for (const ItemP &p : items) if (k == "hidden" ? p->hidden : !p->hidden && (k == "fav" ? p->fav : p->last > 0)) return true; return false; }
    return std::find(inst.begin(), inst.end(), k) != inst.end() || std::find(fx.begin(), fx.end(), k) != fx.end();
  }
  str home() const                                              // the category the picker opens with, and Esc goes back to
  {
    const str h = text("home"); if (!h.empty() && offers(h)) return h;
    return offers("all") ? "all" : !inst.empty() ? inst[0] : !fx.empty() ? fx[0] : offers("fav") ? "fav" : offers("recent") ? "recent" : "all";
  }
};
static bool readData(const char *path, Data &d)
{
  FILE *f = openFile(path, "rb"); if (!f) return false;
  str s; char b[65536]; size_t n; while ((n = fread(b, 1, sizeof(b), f)) > 0) s.append(b, n); fclose(f);
  for (const str &line : split(s, '\n')) {
    const std::vector<str> c = split(line, '\t');
    if (c.size() < 3) continue;
    if (c[0] == "O") d.opt[c[1]] = c[2];
    else if (c[0] == "C") { const std::vector<str> v = c[2].empty() ? std::vector<str>() : split(c[2], '|'); (c[1] == "inst" ? d.inst : c[1] == "fx" ? d.fx : c[1] == "allinst" ? d.allInst : d.allFx) = v; }
    else if (c[0] == "P" && c.size() >= 16) {
      ItemP p = std::make_shared<Item>();
      p->uid = c[1]; p->name = c[2]; p->vendor = c[3]; p->cats = split(c[4], '|'); p->inst = c[5] == "1"; p->has = c[6] == "1"; p->w = atof(c[7].c_str()); p->h = atof(c[8].c_str());
      p->ver = atoi(c[9].c_str()); p->fav = c[10] == "1"; p->hidden = c[11] == "1"; p->uses = atoi(c[12].c_str()); p->last = atof(c[13].c_str()); p->small = c[14]; p->big = c[15];
      p->lname = lower(p->name); p->search = lower(p->name + " " + p->vendor + " " + join(p->cats, " ") + " " + (c.size() > 16 ? c[16] : ""));
      p->order = (int)d.items.size();
      d.items.push_back(p);
    }
  }
  d.dirs = split(d.text("dirs"), '|'); const str col = d.text("dircolor"); if (!col.empty()) d.dirColor = (px_t)strtoul(col.c_str(), 0, 16) & 0xFFFFFF;
  return true;
}
static int score(const Item &p, const str &q)
{
  int total = 0; bool any = false;
  for (const str &w : split(q, ' ')) {
    if (w.empty()) continue;
    any = true;
    const size_t r = p.lname.find(w);
    if (r == 0) total += 100;
    else if (r != str::npos) { const unsigned char c = p.lname[r - 1]; total += (isalnum(c) || c >= 0x80) ? 30 : 60; }
    else if (p.search.find(w) != str::npos) total += 10;
    else return -1;
  }
  return any ? total + std::min(p.uses, 9) : -1;
}

// ------------------------------------------------------------------ background work
static std::mutex g_mx; static std::condition_variable g_cv;
static std::deque<std::function<void()>> g_jobs, g_later, g_done;
static std::vector<std::thread> g_threads; static bool g_quit;
static void work()
{
  for (;;) {
    std::function<void()> j;
    { std::unique_lock<std::mutex> l(g_mx); g_cv.wait(l, [] { return g_quit || !g_jobs.empty() || !g_later.empty(); }); if (g_quit) return;
      std::deque<std::function<void()>> &q = g_jobs.empty() ? g_later : g_jobs; j = std::move(q.front()); q.pop_front(); }
    j();
  }
}
static void job(bool urgent, std::function<void()> f)
{
  if (g_threads.empty()) { const int n = std::max(1, std::min(4, (int)std::thread::hardware_concurrency() - 1)); for (int i = 0; i < n; i++) g_threads.emplace_back(work); }
  { std::lock_guard<std::mutex> l(g_mx); (urgent ? g_jobs : g_later).push_back(std::move(f)); }
  g_cv.notify_one();
}
static void done(std::function<void()> f) { std::lock_guard<std::mutex> l(g_mx); g_done.push_back(std::move(f)); }
static bool collect()                                           // runs finished work on the main thread
{
  std::deque<std::function<void()>> q; { std::lock_guard<std::mutex> l(g_mx); q.swap(g_done); }
  for (auto &f : q) f();
  return !q.empty();
}
static bool working() { std::lock_guard<std::mutex> l(g_mx); return !g_jobs.empty() || !g_done.empty(); }
static void giveBackChains(); static void stopCrew(); static void slotQuit();
void PPViewQuit()
{
  slotQuit();
  giveBackChains();
  PPViewClose(false);
  stopCrew();
  { std::lock_guard<std::mutex> l(g_mx); g_quit = true; }
  g_cv.notify_all();
  for (auto &t : g_threads) t.join();
  g_threads.clear();
}
// A few helpers that draw parts of one frame together with the main thread. They sleep in between.
struct Crew {
  std::mutex m; std::condition_variable go, fin; std::vector<std::thread> t; const std::function<void(int)> *f = nullptr;
  std::atomic<int> next{0}; int parts = 0, turn = 0, busy = 0; bool quit = false;
  void share() { for (int i; (i = next++) < parts; ) (*f)(i); }
  void run(int n, const std::function<void(int)> &g)
  {
    if (t.empty() && !quit) {                                   // at most four threads in all: audio needs the others
      const int k = std::min(3, (int)std::thread::hardware_concurrency() - 1);
      for (int i = 0; i < k; i++) t.emplace_back([this] { int seen = 0; std::unique_lock<std::mutex> l(m); for (;;) { go.wait(l, [&] { return quit || turn != seen; }); if (quit) return; seen = turn; l.unlock(); share(); l.lock(); if (!--busy) fin.notify_one(); } });
    }
    { std::lock_guard<std::mutex> l(m); f = &g; parts = n; next = 0; busy = (int)t.size(); turn++; }
    go.notify_all(); share();
    std::unique_lock<std::mutex> l(m); fin.wait(l, [&] { return !busy; });
  }
  void stop() { { std::lock_guard<std::mutex> l(m); quit = true; } go.notify_all(); for (auto &x : t) x.join(); t.clear(); }
};
static Crew g_crew;
static void stopCrew() { g_crew.stop(); }
static std::map<str, PicP> g_images;                            // decoded thumbnails, kept between openings
static str keyOf(const Item &p, double crop) { char b[64]; snprintf(b, sizeof(b), "#%d#%.0f", p.ver, crop); return p.uid + b; }

// ------------------------------------------------------------------ fonts
struct Font { LICE_CachedFont f; HFONT h = 0; };
static std::map<int, std::unique_ptr<Font>> g_fonts;            // key: pixel height * 2 + bold
static str g_face;                                              // chosen in Settings, or "" for the usual one
static HFONT makeFont(const str &face, int height, int weight)
{
#ifdef _WIN32
  wchar_t w[LF_FACESIZE] = L"Segoe UI";
  if (!face.empty() && !MultiByteToWideChar(CP_UTF8, 0, face.c_str(), -1, w, LF_FACESIZE)) wcscpy(w, L"Segoe UI");
  return CreateFontW(height, 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, w);
#else
  return CreateFont(height, 0, 0, 0, weight, 0, 0, 0, 0, 0, 0, 0, 0, face.empty() ? "Arial" : face.c_str());
#endif
}
static Font &font(double size, bool bold)
{
  const int px = std::max(6, (int)(size + .5));
  std::unique_ptr<Font> &f = g_fonts[px * 2 + bold];
  if (!f) {
    f.reset(new Font);
    f->h = makeFont(g_face, -px, bold ? 600 : 400);
    f->f.SetFromHFont(f->h, LICE_FONT_FLAG_OWNS_HFONT);
    f->f.SetBkMode(TRANSPARENT);
  }
  return *f;
}
static std::map<str, int> g_widths;
static int widthOf(const str &s, double size, bool bold)
{
  auto &cache = g_widths;
  char k[32]; snprintf(k, sizeof(k), "%d|", (int)(size + .5) * 2 + bold);
  auto i = cache.find(k + s); if (i != cache.end()) return i->second;
  if (cache.size() > 6000) cache.clear();
  static LICE_MemBitmap tmp(8, 8);
  RECT r = { 0, 0, 0, 0 };
  font(size, bold).f.DrawText(&tmp, s.c_str(), -1, &r, DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX);
  return cache[k + s] = r.right - r.left;
}
static str fitText(const str &s, double size, bool bold, double w)
{
  if (widthOf(s, size, bold) <= w) return s;
  str o = s;
  while (!o.empty()) {
    size_t n = o.size() - 1; while (n > 0 && ((unsigned char)o[n] & 0xC0) == 0x80) n--;
    o.resize(n); while (!o.empty() && o.back() == ' ') o.pop_back();
    if (widthOf(o + "…", size, bold) <= w) return o + "…";
  }
  return "";
}

// ------------------------------------------------------------------ the view
static HWND g_wnd, g_main;
static double S = 1;                                            // pixels per point

struct View {
  Data data; std::vector<ItemP> gone;
  str filter = "all", query, latin, hot; double thumb = 120;
  int W = 0, H = 0; double doc = 0, stripH = 0;
  Spring scroll, reveal, zoom, lens, plate, plateY; double wheelW = 13; bool scrolling = false; double wheelT = 0;       // wheelT: the last touch of the wheel
  ItemP hover, sel, pressed, dragged, menuItem; POINT downAt = { 0, 0 }, mouse = { -1, -1 };
  bool closing = false, popup = false, dirty = true, gearHot = false, scanHot = false, swapHot = false, ghost = false; double born = 0, last = 0, lostAt = 0;
  str target, said, tagName, tagInfo, label, scanText; double sayUntil = 0, plateX = 0, plateW = 0;
  struct Label { str key, name; Spring x, y, size, a, lit; double w; bool alive; }; std::vector<Label> labels;
  std::unique_ptr<LICE_SysBitmap> fb; LICE_MemBitmap clear, dark;
  int frames = 0; double benchT = 0, benchFrom = 0, worst = 0, benchTo = 0, drawT = 0, showT = 0; int draws = 0; bool benchZoom = false; str benchText;
  double crop() const { return data.num("crop"); }
  bool names() const { return data.num("names") != 0; }
  double maxX() const { return std::max(0., doc - W); }
};
static std::unique_ptr<View> g_v;
static void layoutAll(bool animated, bool keep);
static void frameTick();

static void wake();                                             // makes sure frames are being drawn

static void say(const str &s, double t) { View &v = *g_v; v.said = s; v.sayUntil = now() + t; v.dirty = true; wake(); }

static std::vector<ItemP> chosen(bool inst)
{
  View &v = *g_v; std::vector<ItemP> t; const str &f = v.filter;
  if (!v.query.empty()) {
    std::vector<std::pair<int, ItemP>> k; const str q = lower(v.query);
    for (ItemP &p : v.data.items) if (p->inst == inst && !p->hidden) { int s = score(*p, q); if (s < 0) s = score(*p, v.latin); if (s >= 0) k.push_back({ s, p }); }
    std::stable_sort(k.begin(), k.end(), [](const std::pair<int, ItemP> &a, const std::pair<int, ItemP> &b) { return a.first > b.first; });
    for (auto &e : k) t.push_back(e.second);
    return t;
  }
  for (ItemP &p : v.data.items) {
    if (p->inst != inst || p->hidden != (f == "hidden")) continue;
    if (f == "all" || f == "hidden" || (f == "fav" && p->fav) || (f == "recent" && p->last > 0) || has(p->cats, f)) t.push_back(p);
  }
  if (f == "recent") std::stable_sort(t.begin(), t.end(), [](const ItemP &a, const ItemP &b) { return a->last > b->last; });
  else if (f != "all") std::stable_sort(t.begin(), t.end(), [](const ItemP &a, const ItemP &b) { return a->lname < b->lname; });
  return t;
}
static void sizeOf(const Item &p, double u, double &w, double &h) { h = u * .76; w = h * p.aspect(g_v->crop()); const double k = std::min(1., u * 1.95 / w); w = floor(w * k + .5); h = floor(h * k + .5); }
static double widthAt(const Item &p, double u) { double w, h; sizeOf(p, u, w, h); return w; }
static double rowH(double u) { return u * .97 + (g_v->names() ? 17 * S : 0); }
static void place(std::vector<ItemP> &row, double x0, double W, double y, double u, bool spread)
{
  double sum = 0; for (ItemP &p : row) sum += widthAt(*p, u);
  double gap = u * .2, x = x0; const int n = (int)row.size();
  if (spread && n > 1) gap = (W - sum) / (n - 1); else x = x0 + (W - sum - gap * (n - 1)) / 2;
  for (ItemP &p : row) { double w, h; sizeOf(*p, u, w, h); p->fx = floor(x + .5); p->fy = floor(y + (u * .76 - h) / 2 + .5); p->fw = w; p->fh = h; p->on = true; x += w + gap; }
}
// A fixed number of lines of equal length; each plugin goes to the shortest one, so categories follow each other left to right.
static double lanes(std::vector<ItemP> &items, double x0, double y0, int n, double u)
{
  if (items.empty()) return 0;
  n = std::max(1, std::min(n, (int)items.size()));
  std::vector<std::vector<ItemP>> rows(n); std::vector<double> w(n, -u * .2);
  for (ItemP &p : items) { int b = 0; for (int i = 1; i < n; i++) if (w[i] < w[b] - 1) b = i; rows[b].push_back(p); w[b] += u * .2 + widthAt(*p, u); }
  const double W = *std::max_element(w.begin(), w.end());
  for (int i = 0; i < n; i++) place(rows[i], x0, W, y0 + i * rowH(u), u, true);
  return W;
}
static double arrange()
{
  View &v = *g_v; const double top = 78 * S, side = 44 * S, avail = v.H - v.stripH - top - 10 * S, base = v.thumb * S;
  for (ItemP &p : v.data.items) p->on = false;
  std::vector<ItemP> a = chosen(true), b = chosen(false);
  v.sel = nullptr;
  if (!v.query.empty()) {
    const str q = lower(v.query); auto best = [&](std::vector<ItemP> &l) { return l.empty() ? -1 : std::max(score(*l[0], q), score(*l[0], v.latin)); };
    if (best(b) > best(a)) v.sel = b[0]; else if (!a.empty()) v.sel = a[0];
  }
  const int n = std::max(1, (int)floor((avail + base * .21) / rowH(base)));
  if (v.filter == "all" && v.query.empty()) {
    const double u = std::min(base * 1.25, base * (avail + base * .21) / (n * rowH(base))), y0 = top + (avail - n * rowH(u) + u * .21) / 2;
    double x = side; const double wa = lanes(a, x, y0, n, u);
    if (wa > 0) x += wa + 64 * S;
    return x + lanes(b, x, y0, n, u) + side;
  }
  std::vector<ItemP> all = a; all.insert(all.end(), b.begin(), b.end());
  const double lineW = v.W * .9;
  for (double k = 1.7; k >= .999; k -= .05) {
    const double u = base * k, rh = rowH(u); std::vector<std::vector<ItemP>> rows; double w = 0;
    for (ItemP &p : all) { const double pw = widthAt(*p, u); if (rows.empty() || w + u * .2 + pw > lineW) { rows.emplace_back(); w = -u * .2; } rows.back().push_back(p); w += u * .2 + pw; }
    if (rows.size() * rh - u * .21 > avail) continue;
    const double y0 = top + (avail - rows.size() * rh + u * .21) / 2;
    for (size_t i = 0; i < rows.size(); i++) place(rows[i], v.W * .05, lineW, y0 + i * rh, u, i + 1 < rows.size());
    return v.W;
  }
  return side * 2 + lanes(all, side, top + (avail - n * rowH(base) + base * .21) / 2, n, base);
}

// ---- pictures of the plugins: decode once, then bake for the size in use
static void writeName(Pic &t, const str &name);
static void askTile(const ItemP &p, bool urgent)
{
  View &v = *g_v; const int w = (int)p->fw, h = (int)p->fh;
  if (w < 2 || h < 2 || (p->tile && p->tw == w && p->th == h) || p->baking) return;
  p->baking = true;
  const double s = S, crop = v.crop(), cut = p->cut(crop); const str key = keyOf(*p, crop), big = p->big, small = p->small;
  PicP src = p->src; if (!src && p->has) { auto i = g_images.find(key); if (i != g_images.end()) src = p->src = i->second; }
  const bool want = p->has; const ItemP me = p; const int keepW = (int)std::min(1000., 460 * std::max(1., S / 2));
  job(urgent, [=] {
    PicP in = src; if (!in && want) { in = decode(big, keepW, cut); if (!in) in = decode(small, keepW, cut); }
    PicP t = bake(in, w, h, s, .55, 7 * s);
    done([=] {
      if (in) g_images[key] = in; else if (want) me->has = false;
      if (!me->has && g_v) writeName(*t, me->name);
      me->src = in; me->tile = t; me->tw = w; me->th = h; me->baking = false;
      if (g_v) g_v->dirty = true;
    });
  });
}
static void askVisible(bool rest)
{
  View &v = *g_v; const double x = v.scroll.to;
  for (ItemP &p : v.data.items) if (p->on && p->fx < std::max(x, v.scroll.v) + v.W + 900 * S && p->fx + p->fw > std::min(x, v.scroll.v) - 900 * S) askTile(p, true);
  if (rest) for (ItemP &p : v.data.items) if (p->on) askTile(p, false);
}

// ---- category names
static void buildStrip(bool animated)
{
  View &v = *g_v; int fav = 0, rec = 0, hid = 0;
  for (ItemP &p : v.data.items) { if (p->hidden) hid++; else { fav += p->fav; rec += p->last > 0; } }
  std::vector<std::pair<str, str>> every; if (v.data.offers("all")) every.push_back({ "all", "All" });
  for (const str &c : v.data.inst) every.push_back({ c, c });
  for (const str &c : v.data.fx) every.push_back({ c, c });
  if (fav) every.push_back({ "fav", "Favorites" });
  if (rec) every.push_back({ "recent", "Recent" });
  if (hid) every.push_back({ "hidden", "Hidden" });
  const double gap = 28 * S, nf = 16 * S, bf = 25 * S; double sum = 0;
  auto room = [&](const str &n) { return widthOf(n, nf, false) + gap; };
  for (auto &e : every) sum += room(e.second);
  const int n = std::max(1, (int)ceil(sum / std::max(100. * S, v.W - (v.data.text("switch").empty() ? 220 : 300) * S)));
  std::vector<std::vector<std::pair<str, str>>> lines(1); double lw = 0;
  for (auto &e : every) { if (!lines.back().empty() && lw + room(e.second) / 2 > sum / n && (int)lines.size() < n) { lines.emplace_back(); lw = 0; } lines.back().push_back(e); lw += room(e.second); }
  const double lh = 31 * S; v.stripH = lines.size() * lh + 16 * S;
  for (auto &l : v.labels) l.alive = false;
  double y = v.H - v.stripH + 4 * S;
  for (auto &line : lines) {
    auto big = [&](const str &k) { return k == v.filter && v.query.empty(); };
    double w = -gap; for (auto &e : line) w += widthOf(e.second, big(e.first) ? bf : nf, false) + gap;
    double x = (v.W - w) / 2;
    for (auto &e : line) {
      const bool on = big(e.first); const double ew = widthOf(e.second, on ? bf : nf, false);
      View::Label *l = nullptr; for (auto &c : v.labels) if (c.key == e.first) l = &c;
      const bool fresh = !l;
      if (!l) { v.labels.emplace_back(); l = &v.labels.back(); l->key = e.first; l->name = e.second; l->lit.set(.62); }
      l->alive = true; l->w = ew; l->x.to = x + ew / 2; l->y.to = y + lh / 2; l->size.to = on ? 25 : 16;
      if (fresh || !animated) { l->x.set(l->x.to); l->y.set(l->y.to); l->size.set(l->size.to); }
      x += ew + gap;
    }
    y += lh;
  }
  v.labels.erase(std::remove_if(v.labels.begin(), v.labels.end(), [](const View::Label &l) { return !l.alive; }), v.labels.end());
}
static void paintStrip()
{
  View &v = *g_v;
  for (auto &l : v.labels) l.lit.to = (l.key == v.filter && v.query.empty()) || l.key == v.hot || (v.hover && v.query.empty() && has(v.hover->cats, l.key)) ? 1 : .62;
}
static str stripAt(double x, double y) { for (auto &l : g_v->labels) if (fabs(x - l.x.to) < l.w / 2 + 13 * S && fabs(y - l.y.to) < 15.5 * S) return l.key; return ""; }

// ---- highlight
static void lift(const ItemP &p, bool big)
{
  View &v = *g_v; v.hover = p;
  const double sx = v.scroll.to; double z = 1.08;
  if (big && p->has) z = std::min(std::max(1.5, std::min(3.2, v.thumb * S * 3.2 / p->fw)), std::min(.6 * v.H, v.H - v.stripH - 80 * S) / p->fh);
  z = std::max(1.04, z);
  const double w = p->fw * z, h = p->fh * z;
  double cx = p->fx + p->fw / 2, cy = p->fy + p->fh / 2;
  cx = std::max(sx + w / 2 + 12 * S, std::min(sx + v.W - w / 2 - 12 * S, cx));
  cy = std::max(h / 2 + 12 * S, std::min(v.H - v.stripH - h / 2 - (big ? 56 : -20) * S, cy));
  p->x.to = cx; p->y.to = cy; p->s.to = z; p->ring.to = 1; p->z = 100; p->stiff = 40;
  if (big && p->has) {
    const ItemP me = p; const str path = p->big; const double s = S, cut = p->cut(v.crop()); const int tw = (int)(w + .5), th = (int)(h + .5); PicP src = p->src;
    job(true, [=] { PicP in = decode(path, 1400, cut); if (!in) in = src; if (!in) return; PicP t = bake(in, tw, th, s, .8, 11 * s); done([=] { if (g_v && g_v->hover == me) { me->hero = t; g_v->dirty = true; } }); });
  }
  v.tagName = p->name; v.tagInfo = p->vendor.empty() ? join(p->cats, ", ") : p->vendor + "  ·  " + join(p->cats, ", ");
  v.plateW = std::min(v.W * .6, (double)std::max(widthOf(p->name, 15 * S, true), widthOf(v.tagInfo, 12 * S, false)) + 28 * S);
  v.plateX = std::max(8 * S, std::min(v.W - v.plateW - 8 * S, cx - sx - v.plateW / 2));
  v.plateY.to = cy + h / 2 + 12 * S; if (v.plate.v < .05) v.plateY.set(v.plateY.to - 8 * S); else v.plateY.set(v.plateY.to);
  v.plate.to = 1;
  paintStrip(); wake();
}
static void endHover()
{
  View &v = *g_v; ItemP p = v.hover; if (!p) return;
  v.hover = nullptr;
  p->x.to = p->fx + p->fw / 2; p->y.to = p->fy + p->fh / 2; p->s.to = 1; p->ring.to = 0; p->z = 50; p->stiff = 32; p->hero = nullptr;
  v.plate.to = 0; paintStrip(); wake();
}
static ItemP itemAt(double x, double y)
{
  View &v = *g_v; x += v.scroll.v; const double m = 5 * S;
  for (ItemP &p : v.data.items) if (p->on && x >= p->fx - m && x < p->fx + p->fw + m && y >= p->fy - m && y < p->fy + p->fh + m) return p;
  return nullptr;
}
static bool overGear(double x, double y) { return x > g_v->W - 100 * S && y > 10 * S && y < 44 * S; }
static bool overScan(double x, double y) { return !g_v->scanText.empty() && x > g_v->W - 118 * S - widthOf(g_v->scanText, 13 * S, false) - 8 * S && x < g_v->W - 104 * S && y > 10 * S && y < 44 * S; }
static str swapText() { return g_v->data.text("switch"); }
static bool overSwap(double x, double y) { const str t = swapText(); return !t.empty() && x > g_v->W - 26 * S - widthOf(t, 13 * S, false) && y > g_v->H - 44 * S; }
// The list has all but stopped: the plugin under the cursor can light up, the last pixels are not waited for
static bool settled() { View &v = *g_v; return fabs(v.scroll.to - v.scroll.v) < 6 * S && now() - v.wheelT > .07; }
static void hoverAt(double x, double y)
{
  View &v = *g_v;
  if (v.scrolling && settled()) v.scrolling = false;
  if (v.scrolling || v.pressed || v.dragged || v.closing || v.popup) return;
  const str hot = stripAt(x, y); if (hot != v.hot) { v.hot = hot; paintStrip(); wake(); }
  const bool g = overGear(x, y), c = overScan(x, y), o = overSwap(x, y); if (g != v.gearHot || c != v.scanHot || o != v.swapHot) { v.gearHot = g; v.scanHot = c; v.swapHot = o; v.dirty = true; wake(); }
  ItemP p = !hot.empty() || y < 70 * S ? nullptr : itemAt(x, y);
  if (p == v.hover || (!p && v.hover == v.sel && v.sel)) return;
  endHover();
  if (p) lift(p, true); else if (v.sel) lift(v.sel, false);
}

// ---- layout with movement
static void layoutAll(bool animated, bool keep)
{
  View &v = *g_v; endHover(); v.scrolling = false;
  const double before = v.scroll.v; v.scroll.vel = 0;
  buildStrip(animated);
  v.doc = std::max((double)v.W, arrange());
  const double x = keep ? std::max(0., std::min(v.maxX(), before)) : 0, shift = x - before, near0 = x - 500 * S, near1 = x + v.W + 500 * S;
  v.scroll.set(x);
  for (ItemP &p : v.data.items) {
    if (p->on) {
      const double cx = p->fx + p->fw / 2, cy = p->fy + p->fh / 2, was = p->tw > 0 ? p->tw : p->fw;
      const bool seen = (p->fx < near1 && p->fx + p->fw > near0) || (p->shown && p->x.v + shift < near1 && p->x.v + shift > near0);
      if (animated && seen && p->shown) { p->x.v += shift; p->s.v *= was / p->fw; p->x.vel = p->y.vel = p->s.vel = 0; }
      else { p->x.set(cx); p->y.set(cy); p->s.set(1); p->a.set(1); if (animated && seen) { p->s.v = .8; p->a.v = 0; } }
      p->x.to = cx; p->y.to = cy; p->s.to = 1; p->a.to = 1; p->z = 0; p->shown = true; p->stiff = 13.8;
    } else if (p->shown) {
      if (animated) { p->x.v += shift; p->x.to = p->x.v; p->y.to = p->y.v; p->x.vel = p->y.vel = 0; p->a.to = 0; p->s.to = .85 * p->s.v; p->stiff = 22; }
      else p->shown = false;
    }
  }
  askVisible(true);
  int missing = 0; for (ItemP &p : v.data.items) if (!p->hidden && !p->has) missing++;
  missing = std::min(missing, (int)v.data.num("missing"));
  char b[64]; snprintf(b, sizeof(b), "Capture previews: %d", missing); v.scanText = missing ? b : "";
  v.lens.to = v.query.empty() ? 1 : 0;
  if (v.sel) lift(v.sel, false);
  paintStrip(); v.dirty = true; wake();
}
static void choose(str cat) { View &v = *g_v; if (cat == v.filter && v.query.empty() && cat != "all") cat = v.data.home(); v.filter = cat; v.query = v.latin = ""; layoutAll(true, false); }
static void type(const str &q) { View &v = *g_v; v.query = q; v.latin = latinKeys(lower(q)); layoutAll(true, false); }

// ---- scrolling
static void glide(double x, double w) { View &v = *g_v; if (!v.scrolling) { v.scrolling = true; if (v.hover != v.sel || !v.sel) endHover(); } v.wheelW = w; v.wheelT = now(); v.scroll.to = std::max(0., std::min(v.maxX(), x)); askVisible(false); wake(); }
static void wheel(int delta, bool sideways)
{
  View &v = *g_v; if (v.dragged || v.popup || v.closing) return;
  if (ctrlDown() && !sideways) {                                // also what a pinch on a Windows touchpad sends
    const double t = std::max(60., std::min(240., v.thumb * pow(1.1, delta / 120.)));
    if (t != v.thumb) { v.thumb = t; layoutAll(true, true); emit("thumb\t%.0f", t); }
    return;
  }
#ifdef _WIN32
  if (sideways) delta = -delta;
#endif
  const bool fine = delta % 120 != 0;                           // touchpads and free wheels report small steps
  if (v.sel && v.hover == v.sel) { endHover(); v.sel = nullptr; }
  glide(v.scroll.to - delta * (fine ? .9 : 1.25) * S, fine ? 45 : 22);
}
static void step(int dx, int dy)
{
  View &v = *g_v; ItemP cur = v.hover ? v.hover : v.sel, best; double bd = 0; const double sx = v.scroll.to;
  if (!cur) { for (ItemP &p : v.data.items) if (p->on && p->fx + p->fw > sx && p->fx < sx + v.W && (!best || p->fx + p->fy * 2 < best->fx + best->fy * 2)) best = p; }
  else for (ItemP &p : v.data.items) if (p->on && p != cur) {
    const double ox = p->fx + p->fw / 2 - cur->fx - cur->fw / 2, oy = p->fy + p->fh / 2 - cur->fy - cur->fh / 2, along = ox * dx + oy * dy, across = fabs(ox * dy) + fabs(oy * dx);
    if (along <= 2 || (dx && across > cur->fh * .6 + 10 * S)) continue;
    const double d = along + across * 2.5; if (!best || d < bd) { best = p; bd = d; }
  }
  if (!best) return;
  endHover(); const double m = 160 * S;
  v.sel = best;
  const double x = best->fx < sx + m ? best->fx - m : best->fx + best->fw > sx + v.W - m ? best->fx + best->fw + m - v.W : sx;
  if (x != sx) glide(x, 13);
  lift(best, true);
}

// ------------------------------------------------------------------ drawing
// Text as a picture, with its shadow. Laying out letters is slow, drawing the picture again is not.
static std::map<str, PicP> g_texts;
static PicP textPic(const str &s, double size, bool bold, bool shadow, px_t col = 0xFFFFFF)
{
  auto &cache = g_texts; static double scale;
  if (scale != S || cache.size() > 1500) { cache.clear(); scale = S; }
  char k[48]; snprintf(k, sizeof(k), "%d|%x|", (int)(size + .5) * 4 + bold * 2 + shadow, (unsigned)col);
  PicP &o = cache[k + s]; if (o) return o;
  Font &f = font(size, bold); const int o1 = shadow ? std::max(1, (int)(S + .5)) : 0, w = widthOf(s, size, bold) + 4, h = f.f.GetLineHeight() + 4;
  static LICE_MemBitmap b; b.resize(w, h); LICE_Clear(&b, 0);
  f.f.SetTextColor(LICE_RGBA(255, 255, 255, 255)); f.f.SetCombineMode(LICE_BLIT_MODE_COPY, 1);
  RECT r = { 0, 0, w, h }; f.f.DrawText(&b, s.c_str(), -1, &r, DT_SINGLELINE | DT_NOPREFIX | DT_LEFT | DT_TOP | DT_NOCLIP);
  o = std::make_shared<Pic>(); o->w = w; o->h = h + 2 * o1; o->d.resize((size_t)w * o->h);
  const px_t *d = (const px_t *)b.getBits(); const int span = b.getRowSpan();
  auto ink = [&](int x, int y) { return y < 0 || y >= h ? 0. : (d[(size_t)y * span + x] >> 8 & 255) / 255.; };
  for (int y = 0; y < o->h; y++) for (int x = 0; x < w; x++) {
    const double a = ink(x, y), sh = shadow ? 1 - (1 - .45 * ink(x, y - o1)) * (1 - .45 * ink(x, y - 2 * o1)) : 0, A = a + sh * (1 - a);
    auto c = [&](int at) { return A > 0 ? (px_t)(a / A * (col >> at & 255) + .5) << at : 0; }; o->d[(size_t)y * w + x] = (px_t)(A * 255 + .5) << 24 | c(16) | c(8) | c(0);
  }
  return o;
}
// A frame is first written down as steps, then drawn in horizontal bands by several threads.
struct Op { enum { EDITOR, FILL, PUT, SCALED, RECTANGLE } kind; PicP p; double x, y, w, h, r, line, alpha; px_t col; };
static std::vector<Op> g_ops;
static void opPut(const PicP &p, int x, int y, double alpha) { if (alpha > .003 && y < g_v->H && y + p->h > 0 && x < g_v->W && x + p->w > 0) g_ops.push_back({ Op::PUT, p, (double)x, (double)y, 0, 0, 0, 0, alpha, 0 }); }
static void opRect(double x, double y, double w, double h, double r, double line, px_t col, double alpha) { if (alpha > 0) g_ops.push_back({ Op::RECTANGLE, nullptr, x, y, w, h, r, line, alpha, col }); }
static void drawText(const str &s, double x, double y, double size, bool bold, double alpha, bool shadow, int align = 0, px_t col = 0xFFFFFF)     // y: centre; align 0 left, 1 centre, 2 right
{
  if (s.empty() || alpha <= .01) return;
  const int w = widthOf(s, size, bold), h = font(size, bold).f.GetLineHeight();
  const int l = (int)floor((align == 1 ? x - w / 2. : align == 2 ? x - w : x) + .5), t = (int)floor(y - h / 2. + .5);
  if (l > g_v->W || l + w < 0) return;
  opPut(textPic(s, size, bold, shadow, col), l, t, alpha);
}
// The name on the card of a plugin without a picture becomes part of the card.
static void writeName(Pic &t, const str &name)
{
  const double fs = 13 * S, room = t.w - 2 * t.pad - 16 * S; str a, b;
  if (room < 10) return;
  if (widthOf(name, fs, true) <= room) a = name;
  else for (const str &q : split(name, ' ')) if (b.empty() && (a.empty() || widthOf(a + " " + q, fs, true) <= room)) a += (a.empty() ? "" : " ") + q; else b += (b.empty() ? "" : " ") + q;
  auto line = [&](const str &full, double dy) {
    const str q = fitText(full, fs, true, room); if (q.empty()) return;
    const PicP p = textPic(q, fs, true, false); const int x0 = (int)floor((t.w - widthOf(q, fs, true)) / 2. + .5), y0 = (int)floor(t.h / 2. + dy - (p->h - 4) / 2. + .5);
    for (int y = 0; y < p->h; y++) for (int x = 0; x < p->w; x++) if (x0 + x >= 0 && x0 + x < t.w && y0 + y >= 0 && y0 + y < t.h) {
      px_t &d = t.d[(size_t)(y0 + y) * t.w + x0 + x]; const unsigned k = p->d[(size_t)y * p->w + x] >> 24; d = (d & 0xFF000000) | mix(d, 0xFFFFFF, (unsigned)(k * 256 / 255 * .88)); }
  };
  line(a, b.empty() ? 0 : -9 * S); if (!b.empty()) line(b, 9 * S);
}
static PicP lensPic()
{
  static PicP o; static double scale; if (o && scale == S) return o;
  scale = S; o = std::make_shared<Pic>(); const double r = 7 * S, c = r + 2; o->w = o->h = (int)ceil(c + r * 1.65 + 2 * S + 2); o->d.resize((size_t)o->w * o->h);
  for (int y = 0; y < o->h; y++) for (int x = 0; x < o->w; x++) {
    const double u = x + .5 - c, v = y + .5 - c, m = std::max(r * .72, std::min(r * 1.65, (u + v) / 2)), ring = r - S;
    const double a = std::max(std::min(1., std::max(0., .5 + S - fabs(hypot(u, v) - ring))), std::min(1., std::max(0., .5 + S - hypot(u - m, v - m))));
    o->d[(size_t)y * o->w + x] = (px_t)(a * 255 + .5) << 24 | 0xFFFFFF;
  }
  return o;
}
static Frame frame(LICE_IBitmap *b) { Frame f; f.w = b->getWidth(); f.h = f.y1 = b->getHeight(); f.d = (px_t *)b->getBits(); f.span = b->getRowSpan(); if (b->isFlipped()) { f.d += (ptrdiff_t)(f.h - 1) * f.span; f.span = -f.span; } return f; }
static void drawItem(Item &p, double reveal, double zoom)
{
  View &v = *g_v; const double al = p.a.v * reveal; if (al <= .004) return;
  const double w = p.fw * p.s.v * zoom, h = p.fh * p.s.v * zoom, cx = (p.x.v - v.scroll.v - v.W / 2.) * zoom + v.W / 2., cy = (p.y.v - v.H / 2.) * zoom + v.H / 2.;
  if (cx + w < -20 * S || cx - w > v.W + 20 * S) return;
  const PicP &t = p.hero ? p.hero : p.tile;
  if (t) {
    const int iw = t->w - 2 * t->pad, ih = t->h - 2 * t->pad; const double kx = w / iw, ky = h / ih;
    if (fabs(w - iw) < .6 && fabs(h - ih) < .6) opPut(t, (int)floor(cx - iw / 2. + .5) - t->pad, (int)floor(cy - ih / 2. + .5) - t->pad, al);
    else g_ops.push_back({ Op::SCALED, t, cx - w / 2 - t->pad * kx, cy - h / 2 - t->pad * ky, t->w * kx, t->h * ky, 0, 0, al, 0 });
  } else opRect(cx - w / 2, cy - h / 2, w, h, 6 * S, 0, 0x30343c, al);
  if (p.ring.v > .01) opRect(floor(cx - w / 2 + .5), floor(cy - h / 2 + .5), floor(w + .5), floor(h + .5), 6 * S, 3 * S, kAccent, al * p.ring.v);
  if (p.has && v.names() && p.s.v < 1.3) {
    if (!p.under || p.underW != p.fw) { p.under = textPic(fitText(p.name, 12 * S, false, p.fw + 20 * S), 12 * S, false, true); p.underW = p.fw; }
    opPut(p.under, (int)floor(cx - (p.under->w - 4) / 2. + .5), (int)floor(cy + h / 2 + 13 * S - font(12 * S, false).f.GetLineHeight() / 2. + .5), al * .85);
  }
  if (p.fav) opRect(cx + w / 2 - 14 * S, cy - h / 2 + 6 * S, 8 * S, 8 * S, 4 * S, 0, 0xffcc00, al);
}
static void describe()                                          // what is on the picture now, from back to front
{
  View &v = *g_v; g_ops.clear();
  if (v.ghost) {                                                // only the plugin under the cursor is left
    const int w = v.fb->getWidth(), h = v.fb->getHeight();
    g_ops.push_back({ Op::FILL, nullptr, 0, 0, 0, 0, 0, 0, 1, 0x15171b });
    if (v.dragged && v.dragged->src) { PicP t = bake(v.dragged->src, w - (int)(16 * S), h - (int)(38 * S), S, 0, S); opPut(t, (int)(8 * S) - t->pad, (int)(8 * S) - t->pad, 1); }
    drawText(fitText(v.label.empty() && v.dragged ? v.dragged->name : v.label, 13 * S, true, w - 10 * S), w / 2., h - 15 * S, 13 * S, true, 1, false, 1);
    return;
  }
  const double rv = std::max(0., std::min(1., v.reveal.v));
  g_ops.push_back({ Op::EDITOR, nullptr, 0, 0, 0, 0, 0, 0, rv, 0 });
  std::vector<Item *> top;
  for (ItemP &p : v.data.items) if (p->shown) { if (p->z) top.push_back(p.get()); else drawItem(*p, rv, v.zoom.v); }
  std::stable_sort(top.begin(), top.end(), [](Item *x, Item *y) { return x->z < y->z; });
  for (Item *p : top) if (p->z < 100) drawItem(*p, rv, v.zoom.v);
  for (auto &l : v.labels) {
    const px_t c = v.data.color(l.key); const double a = c == 0xFFFFFF ? l.lit.v : .85 + (l.lit.v - .62) * .15 / .38;      // a color is darker than white
    drawText(l.name, l.x.v, l.y.v, l.size.v * S, false, a * rv, true, 1, c);
  }
  const double mid = v.W / 2.;
  if (v.lens.v > .01) opPut(lensPic(), (int)floor(mid - 9 * S - 2 + .5), (int)floor(20 * S - 2 + .5), v.lens.v * .9 * rv);       // magnifying glass
  if (!v.query.empty()) {
    drawText(v.query, mid, 30 * S, 22 * S, true, rv, true, 1);
    if (fmod(now(), 1.1) < .6) opRect(floor(mid + widthOf(v.query, 22 * S, true) / 2. + 4 * S), 18 * S, std::max(2., 2 * S), 24 * S, S, 0, kAccent, rv);
  }
  const bool told = now() < v.sayUntil;
  drawText(told ? v.said : v.target, mid, 57 * S, 14 * S, false, (told ? 1 : .72) * rv, true, 1);
  drawText("Settings", v.W - 18 * S, 27 * S, 13 * S, false, (v.gearHot ? 1 : .65) * rv, true, 2);
  drawText(swapText(), v.W - 18 * S, v.H - 27 * S, 13 * S, false, (v.swapHot ? 1 : .65) * rv, true, 2);      // Settings in the top corner, this one in the bottom corner
  drawText(v.scanText, v.W - 110 * S, 27 * S, 13 * S, false, (v.scanHot ? 1 : .65) * rv, true, 2);
  for (Item *p : top) if (p->z >= 100) drawItem(*p, rv, v.zoom.v);
  if (v.plate.v > .01) {
    const double al = v.plate.v * rv, h = 49 * S;
    for (int i = 4; i > 0; i--) opRect(v.plateX - i * S, v.plateY.v - i * S + 3 * S, v.plateW + 2 * i * S, h + 2 * i * S, (9 + i) * S, 0, 0, al * .09);
    opRect(v.plateX, v.plateY.v, v.plateW, h, 9 * S, 0, 0x08080a, al * .95);
    drawText(fitText(v.tagName, 15 * S, true, v.plateW - 26 * S), v.plateX + 14 * S, v.plateY.v + 16 * S, 15 * S, true, al, false);
    drawText(fitText(v.tagInfo, 12 * S, false, v.plateW - 26 * S), v.plateX + 14 * S, v.plateY.v + 34 * S, 12 * S, false, al * .65, false);
  }
}
static void render()
{
  View &v = *g_v; describe();
  const Frame whole = frame(v.fb.get()), a = v.ghost ? whole : frame(&v.clear), b = v.ghost ? whole : frame(&v.dark);
  const int parts = whole.h > 300 ? whole.h / 32 : 1;            // a band this low stays in the processor cache
  g_crew.run(parts, [&](int i) {
    Frame f = whole; f.y0 = (int)((long long)whole.h * i / parts); f.y1 = (int)((long long)whole.h * (i + 1) / parts);
    for (const Op &o : g_ops) switch (o.kind) {
      case Op::EDITOR: { const unsigned k = (unsigned)(o.alpha * 256 + .5);
        for (int y = f.y0; y < f.y1; y++) { px_t *d = f.d + (ptrdiff_t)y * f.span; const px_t *q = b.d + (ptrdiff_t)y * b.span; if (k >= 256) memcpy(d, q, (size_t)f.w * 4); else lerpRow(d, a.d + (ptrdiff_t)y * a.span, q, f.w, k); }
        break; }
      case Op::FILL: for (int y = f.y0; y < f.y1; y++) std::fill_n(f.d + (ptrdiff_t)y * f.span, f.w, o.col); break;
      case Op::PUT: put(f, *o.p, (int)o.x, (int)o.y, o.alpha); break;
      case Op::SCALED: putScaled(f, *o.p, o.x, o.y, o.w, o.h, o.alpha); break;
      case Op::RECTANGLE: roundRect(f, o.x, o.y, o.w, o.h, o.r, o.line, o.col, o.alpha); break;
    }
  });
}
static void present(HDC dc) { View &v = *g_v; if (v.fb) BitBlt(dc, 0, 0, v.fb->getWidth(), v.fb->getHeight(), v.fb->getDC(), 0, 0, SRCCOPY); }

// ------------------------------------------------------------------ frames
// Windows: a helper thread waits for the compositor and asks for one frame per refresh. Elsewhere: a timer.
enum { WM_PPFRAME = WM_USER + 77 };
static std::atomic<bool> g_run(false), g_pending(false);
#ifdef _WIN32
static std::thread g_pace; static std::atomic<bool> g_paceQuit(false); static HANDLE g_paceEv;
static std::atomic<double> g_beat(0);                           // when the screen was last refreshed
static void pace(HWND w)
{
  typedef HRESULT(WINAPI * Flush)(); HMODULE m = LoadLibraryA("dwmapi.dll"); Flush flush = 0;
  if (m) *(FARPROC *)&flush = GetProcAddress(m, "DwmFlush");
  while (!g_paceQuit) {
    if (!g_run) { WaitForSingleObject(g_paceEv, 1000); continue; }
    const double t = now();
    if (!flush || FAILED(flush()) || now() - t < .001) Sleep(7);
    g_beat = now();
    if (g_run && !g_paceQuit && !g_pending.exchange(true)) PostMessage(w, WM_PPFRAME, 0, 0);
  }
  if (m) FreeLibrary(m);
}
#endif
static void wake()
{
  if (g_run.exchange(true)) return;
  if (g_v) g_v->last = 0;
#ifdef _WIN32
  SetEvent(g_paceEv);
#else
  if (g_wnd) SetTimer(g_wnd, 1, 8, 0);
#endif
}
static void hush()
{
  g_run = false;
#ifndef _WIN32
  if (g_wnd) KillTimer(g_wnd, 1);
#endif
}
static void destroy();
static void frameTick()
{
  if (!g_v || !g_wnd) return;
  View &v = *g_v; double t = now();
#ifdef _WIN32
  { const double b = g_beat; if (t - b < .05 && b > v.last) t = b; }           // steps follow the screen, not the moment the message arrived
#endif
  const double dt = v.last > 0 ? std::min(.05, t - v.last) : 1 / 60.; v.last = t;
  bool move = collect();
  if (v.benchTo > 0) {
    if (v.frames++) v.worst = std::max(v.worst, t - v.benchT);
    v.benchT = t;
    if (v.benchZoom) v.zoom.set(1.06 + .05 * cos((t - v.benchFrom) * 5)); else v.scroll.set(v.maxX() * (.5 - .5 * cos((t - v.benchFrom) * 3))); askVisible(false); move = true;
    if (t > v.benchTo) { char b[160]; snprintf(b, sizeof(b), "%.1f fps, worst %.1f ms, drawing %.2f ms, showing %.2f ms", v.frames / (t - v.benchFrom), v.worst * 1000, v.drawT / std::max(1, v.draws) * 1000, v.showT / std::max(1, v.draws) * 1000); v.benchText = b; v.benchTo = 0; }
  }
  if (v.scroll.step(dt, v.wheelW, .3)) move = true;
  if (v.scrolling && settled()) { v.scrolling = false; move = true; if (!v.hover) hoverAt(v.mouse.x, v.mouse.y); }
  if (v.scrolling) move = true;
  move |= v.reveal.step(dt, v.closing ? 26 : 28, .003); move |= v.zoom.step(dt, v.closing ? 22 : 20, .0005); move |= v.lens.step(dt, 20, .01);
  move |= v.plate.step(dt, 32, .01); move |= v.plateY.step(dt, 32, .2);
  for (ItemP &p : v.data.items) if (p->shown) {
    bool m = p->x.step(dt, p->stiff, .1); m |= p->y.step(dt, p->stiff, .1); m |= p->s.step(dt, p->stiff, .0008); m |= p->a.step(dt, 20, .01); m |= p->ring.step(dt, 45, .01);
    if (!m && p->z == 50) p->z = 0;
    if (!m && !p->on && p->a.to == 0) p->shown = false;
    move |= m;
  }
  for (auto &l : v.labels) { move |= l.x.step(dt, 16, .1); move |= l.y.step(dt, 16, .1); move |= l.size.step(dt, 16, .05); move |= l.lit.step(dt, 22, .01); }
  if (v.closing && v.reveal.v < .02) { destroy(); return; }
  if (v.lostAt > 0 && t - v.lostAt > .12) { v.lostAt = 0; if (GetForegroundWindow() != g_wnd && !v.closing && !v.popup && !v.dragged) emit("close"); }
  static int blink; const int bl = v.query.empty() ? 0 : 1 + (fmod(t, 1.1) < .6); if (bl != blink) { blink = bl; move = true; }
  static bool told; if (told != (t < v.sayUntil)) { told = !told; move = true; }
  if (move || v.dirty) {
    v.dirty = false; const double t0 = now(); render(); const double t1 = now();
    HDC dc = GetDC(g_wnd); if (dc) { present(dc); ReleaseDC(g_wnd, dc); }
    v.drawT += t1 - t0; v.showT += now() - t1; v.draws++;
#ifndef _WIN32
    InvalidateRect(g_wnd, NULL, FALSE);
#endif
  }
  else if (v.query.empty() && !working() && v.lostAt <= 0 && t > v.sayUntil) hush();
}

// ------------------------------------------------------------------ input
static void menu(int x, int y)
{
  View &v = *g_v; ItemP p = itemAt(x, y); if (!p) return;
  if (v.hover != p) { endHover(); lift(p, true); }
  HMENU m = CreatePopupMenu(), c = CreatePopupMenu(); int id = 1; std::vector<str> ev(1);
  auto put = [&](HMENU to, const char *t, const str &e, bool on) {
    MENUITEMINFO i = { sizeof(MENUITEMINFO), }; i.fMask = MIIM_ID | MIIM_STATE | MIIM_TYPE; i.fType = MFT_STRING; i.fState = on ? MFS_CHECKED : 0; i.wID = id++; i.dwTypeData = (char *)t;
    ev.push_back(e); InsertMenuItem(to, GetMenuItemCount(to), TRUE, &i);
  };
  auto line = [&](HMENU to) { MENUITEMINFO i = { sizeof(MENUITEMINFO), }; i.fMask = MIIM_TYPE; i.fType = MFT_SEPARATOR; InsertMenuItem(to, GetMenuItemCount(to), TRUE, &i); };
  put(m, "Add to Selected Track", "add", false); put(m, "Add on a New Track", "addnew", false); line(m); put(m, "Favorite", "fav", p->fav);
  for (const str &n : p->inst ? v.data.allInst : v.data.allFx) put(c, n.c_str(), "cat\t" + n, has(p->cats, n));
  line(c); put(c, "Custom...", "custom", false); put(c, "Detect Automatically", "auto", false);
  { MENUITEMINFO i = { sizeof(MENUITEMINFO), }; i.fMask = MIIM_TYPE | MIIM_SUBMENU; i.fType = MFT_STRING; i.hSubMenu = c; i.dwTypeData = (char *)"Category"; InsertMenuItem(m, GetMenuItemCount(m), TRUE, &i); }
  line(m); put(m, "Update Preview...", "retake", false); put(m, "Choose Picture...", "picture", false); if (p->has) put(m, "Delete Preview", "delprev", false); put(m, p->hidden ? "Unhide" : "Hide", "hide", false);
  POINT at = { x, y }; ClientToScreen(g_wnd, &at);
  v.popup = true; const int r = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_LEFTALIGN | TPM_TOPALIGN, at.x, at.y, 0, g_wnd, NULL);
  DestroyMenu(m);
  if (!g_v) return;                                             // closed while the menu was open
  g_v->popup = false; wake();
  if (r <= 0 || r >= (int)ev.size()) return;
  const str &e = ev[r];
  if (e == "add") emit("add\t%s\t0", p->uid.c_str());
  else if (e == "retake" || e == "custom" || e == "picture") emit("%s\t%s\t%s\t%.0f\t%s", e.c_str(), p->uid.c_str(), g_v->filter.c_str(), g_v->scroll.v, g_v->query.c_str());
  else if (e.compare(0, 4, "cat\t") == 0) emit("cat\t%s\t%s", p->uid.c_str(), e.c_str() + 4);
  else emit("%s\t%s", e.c_str(), p->uid.c_str());
}
static void sizeFrame(int w, int h) { View &v = *g_v; if (!v.fb) v.fb.reset(new LICE_SysBitmap(w, h)); else v.fb->resize(w, h); }
static void moveGhost()
{
  POINT m; GetCursorPos(&m); View &v = *g_v;                     // beside the cursor, so that the track below stays visible
  SetWindowPos(g_wnd, NULL, m.x + (int)(14 * S), m.y + (int)(14 * S), v.fb->getWidth(), v.fb->getHeight(), SWP_NOZORDER | SWP_NOACTIVATE);
}
static void startDrag()
{
  View &v = *g_v; v.dragged = v.pressed; v.ghost = true; v.label = v.dragged->name;
  const int w = (int)(166 * S), h = (int)(std::min(150., 150 / v.dragged->aspect(v.crop())) * S + 38 * S);
  sizeFrame(w, h); moveGhost(); v.dirty = true; wake();
  emit("drag\t%s", v.dragged->uid.c_str());
}
static void mouseDown(int x, int y)
{
  View &v = *g_v; if (v.closing) return;
  v.downAt.x = x; v.downAt.y = y;
  const str c = stripAt(x, y); if (!c.empty()) { choose(c); v.downAt.x = -9999; return; }
  if (overGear(x, y)) { emit("settings"); v.downAt.x = -9999; return; }
  if (overSwap(x, y)) { emit("switch"); v.downAt.x = -9999; return; }
  if (overScan(x, y)) { emit("scan"); v.downAt.x = -9999; return; }
  v.pressed = itemAt(x, y); SetCapture(g_wnd);
  if (v.pressed && v.hover != v.pressed) { endHover(); lift(v.pressed, true); }
}
static void mouseMove(int x, int y)
{
  View &v = *g_v;
  if (v.dragged) { moveGhost(); return; }
  v.mouse.x = x; v.mouse.y = y;
  if (v.pressed) { if (hypot(x - v.downAt.x, y - v.downAt.y) >= 6 * S) startDrag(); return; }
  hoverAt(x, y);
}
static void mouseUp(int x, int y)
{
  View &v = *g_v; ItemP p = v.pressed; v.pressed = nullptr;
  const bool still = hypot(x - v.downAt.x, y - v.downAt.y) < 6 * S;
  if (v.dragged) {
    POINT m; GetCursorPos(&m); emit("drop\t%s\t%d\t%d", v.dragged->uid.c_str(), (int)m.x, (int)m.y);
    v.dragged = nullptr; if (GetCapture() == g_wnd) ReleaseCapture();
    ShowWindow(g_wnd, SW_HIDE); return;
  }
  if (GetCapture() == g_wnd) ReleaseCapture();
  if (!still) return;
  if (p) emit("add\t%s\t%d", p->uid.c_str(), (int)shiftDown()); else if (!itemAt(x, y)) emit("close");
}
// ch: the character typed, 0 if none
static void key(int vk, int ch)
{
  View &v = *g_v; if (v.closing || v.dragged) return;
  const bool ctrl = ctrlDown(), alt = altDown(); const double page = v.W * .85, x = v.scroll.to;
  switch (vk) {
    case VK_ESCAPE: if (!v.query.empty()) type(""); else if (v.filter != v.data.home()) choose(v.data.home()); else emit("close"); return;
    case VK_RETURN: { ItemP p = v.hover ? v.hover : v.sel; if (p) emit("add\t%s\t%d", p->uid.c_str(), (int)shiftDown()); return; }
    case VK_BACK: if (!v.query.empty()) { str q = v.query; if (ctrl || alt) q = ""; else { size_t n = q.size() - 1; while (n > 0 && ((unsigned char)q[n] & 0xC0) == 0x80) n--; q.resize(n); } type(q); } return;
    case VK_LEFT: step(-1, 0); return; case VK_RIGHT: step(1, 0); return; case VK_UP: step(0, -1); return; case VK_DOWN: step(0, 1); return;
    case VK_PRIOR: glide(x - page, 13); return; case VK_NEXT: glide(x + page, 13); return; case VK_HOME: glide(0, 13); return; case VK_END: glide(v.maxX(), 13); return;
  }
  if (ctrl && vk == 'W') { emit("close"); return; }
  if (ctrl != alt) return;                                      // Ctrl+Alt together is AltGr
  if (ch >= 32 && ch != 127) { str q = v.query; addCode(q, ch); type(q); }
}
static void keyMessage(UINT msg, WPARAM w, LPARAM l)
{
  if (msg != WM_KEYDOWN && msg != WM_SYSKEYDOWN) return;
#ifdef _WIN32
  BYTE st[256]; WCHAR c[8]; int ch = 0;
  if (GetKeyboardState(st)) { const int n = ToUnicode((UINT)w, (l >> 16) & 255, st, c, 8, 0); if (n == 1) ch = c[0]; }
  key((int)w, ch);
#else
  int vk = (int)w, ch = 0;
  if (!(l & FVIRTKEY)) { ch = vk; vk = 0; if (ch == VK_SPACE) ch = ' '; }
  else if ((vk >= 'A' && vk <= 'Z')) ch = (l & FSHIFT) ? vk : vk + 32;
  else if (vk >= '0' && vk <= '9') ch = vk;
  else if (vk >= VK_NUMPAD0 && vk <= VK_NUMPAD9) ch = '0' + vk - VK_NUMPAD0;
  if (vk == 0 && ch < 32) { vk = ch; ch = 0; }
  key(vk, ch);
#endif
}
bool PPViewKey(void *hwnd, unsigned int msg, WPARAM w, LPARAM l)
{
  if (!g_wnd || (HWND)hwnd != g_wnd) return false;
  if (g_v) keyMessage(msg, w, l);
  return true;
}
static LRESULT WINAPI proc(HWND h, UINT msg, WPARAM w, LPARAM l)
{
  if (!g_v || h != g_wnd) return DefWindowProc(h, msg, w, l);
  View &v = *g_v;
  switch (msg) {
    // Windows hands out input only when no posted message waits. A frame that takes longer than a refresh of the screen must not have the next one
    // waiting right behind it: the mouse would stay unheard until nothing moves any more. So the next one is asked for after this one, and the
    // frame itself takes the movements of the mouse and the wheel along. Not past a click: what was before it stays before it.
    case WM_PPFRAME:
#ifdef _WIN32
      if (!(HIWORD(GetQueueStatus(QS_MOUSEBUTTON)) & QS_MOUSEBUTTON)) {
        MSG m; int n = 0;
        for (UINT what : { (UINT)WM_MOUSEMOVE, (UINT)WM_MOUSEWHEEL, (UINT)WM_MOUSEHWHEEL }) while (n++ < 32 && g_wnd == h && PeekMessageW(&m, h, what, what, PM_REMOVE)) DispatchMessageW(&m);
      }
#endif
      if (g_wnd == h) frameTick();
      g_pending = false; return 0;
    case WM_TIMER: if (w == 1) frameTick(); return 0;
    case WM_ERASEBKGND: return 1;
    case WM_PAINT: { PAINTSTRUCT ps; HDC dc = BeginPaint(h, &ps); if (dc) present(dc); EndPaint(h, &ps); return 0; }
    case WM_MOUSEMOVE: mouseMove(GET_X_LPARAM(l), GET_Y_LPARAM(l)); return 0;
    case WM_LBUTTONDOWN: case WM_LBUTTONDBLCLK: mouseDown(GET_X_LPARAM(l), GET_Y_LPARAM(l)); return 0;
    case WM_LBUTTONUP: mouseUp(GET_X_LPARAM(l), GET_Y_LPARAM(l)); return 0;
    case WM_RBUTTONUP: if (!v.dragged && !v.closing) menu(GET_X_LPARAM(l), GET_Y_LPARAM(l)); return 0;
    case WM_CAPTURECHANGED: if (v.pressed && !v.dragged && (HWND)l != h) v.pressed = nullptr; return 0;
    case WM_MOUSEWHEEL: wheel((short)HIWORD(w), false); return 1;
    case WM_MOUSEHWHEEL: wheel((short)HIWORD(w), true); return 1;
    case WM_KEYDOWN: case WM_SYSKEYDOWN: keyMessage(msg, w, l); return 69;      // 69: handled, as SWELL expects it
    case WM_CHAR: case WM_SYSCHAR: return 0;
    case WM_CLOSE: emit("close"); return 0;
    case WM_ACTIVATE:
      if (LOWORD(w) != WA_INACTIVE) { v.lostAt = 0; return 0; }
      if (v.closing || v.dragged || v.popup) return 0;
      if (now() - v.born < .5) { v.born = 0; SetForegroundWindow(h); SetFocus(h); return 0; }      // an FX window took the keyboard back
      if (v.data.num("blur")) { v.lostAt = now(); wake(); }
      return 0;
#ifdef _WIN32
    case WM_SETCURSOR: SetCursor(LoadCursor(NULL, IDC_ARROW)); return TRUE;
    case WM_GETDLGCODE: return DLGC_WANTALLKEYS;
#endif
  }
  return DefWindowProc(h, msg, w, l);
}

// ------------------------------------------------------------------ interface
void PPViewInit(void *main) { g_main = (HWND)main; }
static double g_scale;                                          // tests: display scale
static void setScale()
{
#ifdef _WIN32
  typedef UINT(WINAPI * Dpi)(HWND); static Dpi dpi; static bool once;
  if (!once) { once = true; *(FARPROC *)&dpi = GetProcAddress(GetModuleHandleA("user32.dll"), "GetDpiForWindow"); }
  double s = 1;
  if (dpi && g_main) s = dpi(g_main) / 96.; else { HDC d = GetDC(NULL); s = GetDeviceCaps(d, LOGPIXELSX) / 96.; ReleaseDC(NULL, d); }
#else
  double s = SWELL_GetScaling256() / 256.;
#endif
  S = std::max(.75, std::min(4., g_scale > 0 ? g_scale : s));
}
double PPViewScale() { setScale(); return S; }
static void destroy()
{
  hush(); HWND w = g_wnd; g_wnd = NULL;
#ifdef _WIN32
  g_paceQuit = true; SetEvent(g_paceEv); if (g_pace.joinable()) g_pace.join(); g_pending = false;
#endif
  const bool front = w && GetForegroundWindow() == w;
  std::unique_ptr<View> old = std::move(g_v);
  if (w) DestroyWindow(w);
  if (front && g_main) { SetForegroundWindow(g_main); SetFocus(g_main); }
}
void PPViewClose(bool animated)
{
  if (!g_v) return;
  if (!animated || !g_wnd || !IsWindowVisible(g_wnd)) { destroy(); return; }
  if (g_v->closing) return;
  g_v->closing = true; g_v->reveal.to = 0; g_v->zoom.to = 1.08; g_v->last = 0; wake();
}
static bool grab(View &v, const RECT &r)                        // the editor as it looks now, and a darkened copy
{
  sizeFrame(v.W, v.H);
#ifdef _WIN32
  HDC d = GetDC(NULL); const bool ok = d && BitBlt(v.fb->getDC(), 0, 0, v.W, v.H, d, r.left, r.top, SRCCOPY); if (d) ReleaseDC(NULL, d);
#else
  HDC d = GetDC(g_main); const bool ok = d != 0; if (d) { BitBlt(v.fb->getDC(), 0, 0, v.W, v.H, d, 0, 0, SRCCOPY); ReleaseDC(g_main, d); }
#endif
  v.clear.resize(v.W, v.H); v.dark.resize(v.W, v.H);
  const Frame f = frame(v.fb.get()), a = frame(&v.clear), b = frame(&v.dark); const unsigned k = (unsigned)(std::max(0., std::min(100., v.data.num("dim"))) * 2.56);
  for (int y = 0; y < v.H; y++) for (int x = 0; x < v.W; x++) { const px_t c = ok ? f.d[(ptrdiff_t)y * f.span + x] & 0xFFFFFF : 0x202225; a.d[(ptrdiff_t)y * a.span + x] = c; b.d[(ptrdiff_t)y * b.span + x] = mix(c, 0x0f1217, k); }
  return ok;
}
bool PPViewOpen(const char *file)
{
  if (g_v && !g_v->closing) return true;
  if (g_v) destroy();
  std::unique_ptr<View> n(new View);
  if (!g_main || !readData(file, n->data)) return false;
  setScale();
  const str face = n->data.text("font"); if (face != g_face) { g_face = face; g_fonts.clear(); g_widths.clear(); g_texts.clear(); }
  g_events.clear(); g_v = std::move(n); View &v = *g_v;
  RECT r; GetClientRect(g_main, &r); v.W = std::max(320, (int)(r.right - r.left)); v.H = std::max(240, (int)abs((int)(r.bottom - r.top)));
  POINT p = { 0, 0 }; ClientToScreen(g_main, &p); r.left = p.x; r.top = p.y; r.right = p.x + v.W; r.bottom = p.y + v.H;
  grab(v, r);
  v.filter = v.data.text("filter"); if (v.filter.empty() || !v.data.offers(v.filter)) v.filter = v.data.home();
  v.query = v.data.text("query"); v.latin = latinKeys(lower(v.query)); v.target = v.data.text("target");
  v.thumb = std::max(60., std::min(240., v.data.num("thumb"))); v.born = now();
#ifdef _WIN32
  static ATOM cls;
  if (!cls) { WNDCLASSEXW c = { sizeof(c) }; c.lpfnWndProc = proc; c.hInstance = GetModuleHandle(NULL); c.lpszClassName = L"PluginPickerView"; c.style = CS_DBLCLKS; cls = RegisterClassExW(&c); }
  const bool above = v.data.num("blur") != 0;                   // over pinned FX windows too
  g_wnd = CreateWindowExW(WS_EX_TOOLWINDOW | (above ? WS_EX_TOPMOST : 0), L"PluginPickerView", L"Plugin Picker", WS_POPUP, r.left, r.top, v.W, v.H, g_main, NULL, GetModuleHandle(NULL), NULL);
  if (!g_wnd) { g_v.reset(); return false; }
  if (!g_paceEv) g_paceEv = CreateEvent(NULL, FALSE, FALSE, NULL);
  g_paceQuit = false; g_pending = false; HWND w = g_wnd; g_pace = std::thread([w] { pace(w); });
#else
  g_wnd = CreateDialogParam(NULL, (const char *)(INT_PTR)0x400001, g_main, (DLGPROC)proc, 0);
  if (!g_wnd) { g_v.reset(); return false; }
  SetWindowLong(g_wnd, GWL_STYLE, 0);                           // no title bar
  SetWindowText(g_wnd, "Plugin Picker"); SetWindowPos(g_wnd, NULL, r.left, r.top, v.W, v.H, SWP_NOZORDER | SWP_NOACTIVATE);
#endif
  layoutAll(false, false);
  const double off = v.data.num("offset"); if (off > 0) { v.scroll.set(std::min(off, v.maxX())); askVisible(false); }
  v.reveal.v = 0; v.reveal.to = 1; v.zoom.v = 1.14; v.zoom.to = 1; v.lens.set(v.query.empty() ? 1 : 0);
  render();
  ShowWindow(g_wnd, SW_SHOW); SetForegroundWindow(g_wnd); SetFocus(g_wnd);
  g_run = false; wake(); frameTick();
  return true;
}
bool PPViewRefresh(const char *file)
{
  if (!g_v || g_v->closing) return false;
  Data d; if (!readData(file, d)) return false;
  View &v = *g_v; endHover(); v.sel = v.pressed = nullptr;
  std::map<str, ItemP> old; for (ItemP &p : v.data.items) old[p->uid] = p;
  for (ItemP &p : d.items) { auto i = old.find(p->uid); if (i == old.end()) continue; Item &o = *i->second; p->x = o.x; p->y = o.y; p->s = o.s; p->a = o.a; p->shown = o.shown; if (o.ver == p->ver && o.has == p->has) { p->src = o.src; p->tile = o.tile; p->tw = o.tw; p->th = o.th; } }
  v.data = d; v.target = d.opt["target"];
  if (!v.data.offers(v.filter)) v.filter = v.data.home();      // the category is gone
  layoutAll(true, true); return true;
}
// The families of the system
#ifdef _WIN32
static int CALLBACK eachFont(const LOGFONTW *f, const TEXTMETRICW *, DWORD type, LPARAM to)
{
  char n[256];                                                  // no names for vertical writing, no bitmap fonts, no symbols
  if (f->lfFaceName[0] && f->lfFaceName[0] != '@' && !(type & RASTER_FONTTYPE) && f->lfCharSet != SYMBOL_CHARSET && f->lfCharSet != OEM_CHARSET &&
      WideCharToMultiByte(CP_UTF8, 0, f->lfFaceName, -1, n, sizeof(n), NULL, NULL)) (*(std::map<str, str> *)to)[lower(n)] = n;
  return 1;
}
static void families(std::map<str, str> &to)
{
  HDC dc = GetDC(NULL); LOGFONTW f = { 0 }; f.lfCharSet = DEFAULT_CHARSET;
  EnumFontFamiliesExW(dc, &f, (FONTENUMPROCW)eachFont, (LPARAM)&to, 0); ReleaseDC(NULL, dc);
}
#else
static void families(std::map<str, str> &to)                    // fontconfig, which REAPER uses as well
{
  void *lib = dlopen("libfontconfig.so.1", RTLD_LAZY); if (!lib) return;
  struct Set { int n, room; void **fonts; };
  void *(*parse)(const char *), *(*wanted)(const char *, ...); Set *(*list)(void *, void *, void *); int (*get)(void *, const char *, int, char **); void (*freeSet)(Set *);
  *(void **)&parse = dlsym(lib, "FcNameParse"); *(void **)&wanted = dlsym(lib, "FcObjectSetBuild"); *(void **)&list = dlsym(lib, "FcFontList");
  *(void **)&get = dlsym(lib, "FcPatternGetString"); *(void **)&freeSet = dlsym(lib, "FcFontSetDestroy");
  if (!parse || !wanted || !list || !get || !freeSet) return;
  Set *s = list(NULL, parse(":lang=en:scalable=True"), wanted("family", (char *)NULL)); if (!s) return;
  for (int i = 0; i < s->n; i++) { char *n = NULL; if (!get(s->fonts[i], "family", 0, &n) && n && *n && *n != '.') to[lower(n)] = n; }
  freeSet(s);
}
#endif
const char *PPFonts(const char *family)
{
  static str out; out.clear();
  static std::map<str, str> all; if (!family || !*family || all.empty()) { all.clear(); families(all); }
  if (!family || !*family) { for (auto &f : all) out += (out.empty() ? "" : "\n") + f.second; return out.c_str(); }
  auto f = all.find(lower(family)); if (f == all.end()) return "";
  HFONT h = makeFont(f->second, -200, 400); if (!h) return "";
#ifdef _WIN32
  HDC dc = CreateCompatibleDC(NULL);
#else
  HDC dc = SWELL_CreateMemContext(NULL, 8, 8);
#endif
  HGDIOBJ old = SelectObject(dc, h); TEXTMETRIC m = { 0 }; GetTextMetrics(dc, &m); SelectObject(dc, old);
#ifdef _WIN32
  DeleteDC(dc);
#else
  SWELL_DeleteGfxContext(dc);
#endif
  DeleteObject(h);
  char t[64]; snprintf(t, sizeof(t), "%.3f\t", m.tmHeight > 0 ? m.tmHeight / 200. : 1.2);
  return (out = t + f->second + "\t" + f->second).c_str();
}
const char *PPViewEvent() { static str s; if (g_events.empty()) return ""; s = g_events.front(); g_events.pop_front(); return s.c_str(); }
void PPViewSay(const char *t) { if (g_v) say(t, 2.2); }
void PPViewTarget(const char *t) { if (g_v && g_v->target != t) { g_v->target = t; g_v->dirty = true; wake(); } }
void PPViewDragLabel(const char *t) { if (g_v && g_v->dragged && g_v->label != t) { g_v->label = t; g_v->dirty = true; wake(); } }
void PPViewPreload(const char *file)
{
  Data d; if (!readData(file, d)) return;
  setScale(); const double crop = d.num("crop"); const int keepW = (int)std::min(1000., 460 * std::max(1., S / 2));
  for (ItemP &p : d.items) if (p->has) {
    const str key = keyOf(*p, crop); if (g_images.count(key)) continue;
    const str big = p->big, small = p->small; const double cut = p->cut(crop);
    job(false, [=] { PicP in = decode(big, keepW, cut); if (!in) in = decode(small, keepW, cut); if (in) done([=] { g_images[key] = in; }); });
  }
}

// ------------------------------------------------------------------ taking a picture of a plugin window
static bool savePng(const char *path, int w, int h, const std::function<const px_t *(int)> &row)
{
  std::vector<unsigned char> raw((size_t)(w * 3 + 1) * h), z(compressBound((uLong)raw.size()));
  for (int y = 0; y < h; y++) {
    unsigned char *o = &raw[(size_t)y * (w * 3 + 1)]; const px_t *p = row(y); *o++ = 1;       // filter "Sub"
    int a = 0, b = 0, c = 0;
    for (int x = 0; x < w; x++) { const int r = p[x] >> 16 & 255, g = p[x] >> 8 & 255, l = p[x] & 255; *o++ = (unsigned char)(r - a); *o++ = (unsigned char)(g - b); *o++ = (unsigned char)(l - c); a = r; b = g; c = l; }
  }
  uLongf n = (uLongf)z.size(); if (compress2(z.data(), &n, raw.data(), (uLong)raw.size(), 6) != Z_OK) return false;
  FILE *f = openFile(path, "wb"); if (!f) return false;
  auto be = [](unsigned char *p, unsigned v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; };
  auto chunk = [&](const char *type, const unsigned char *d, unsigned len) {
    unsigned char b[4]; be(b, len); fwrite(b, 1, 4, f); fwrite(type, 1, 4, f); if (len) fwrite(d, 1, len, f);
    uLong c = crc32(0, (const Bytef *)type, 4); if (len) c = crc32(c, d, len); be(b, (unsigned)c); fwrite(b, 1, 4, f);
  };
  unsigned char head[13]; be(head, w); be(head + 4, h); head[8] = 8; head[9] = 2; head[10] = head[11] = head[12] = 0;
  fwrite("\x89PNG\r\n\x1a\n", 1, 8, f); chunk("IHDR", head, 13); chunk("IDAT", z.data(), (unsigned)n); chunk("IEND", 0, 0);
  const bool ok = !ferror(f); return fclose(f) == 0 && ok;
}
static bool savePng(const char *path, const Pic &p) { return savePng(path, p.w, p.h, [&](int y) { return &p.d[(size_t)y * p.w]; }); }
static bool plain(const Frame &f, int top = 0)                  // one single colour from the row "top" down: nothing was drawn
{
  const px_t c = f.d[(ptrdiff_t)(top + 2) * f.span + 3] & 0xFFFFFF;
  for (int y = top ? top + 2 : 0; y < f.h; y += 3) for (int x = 0; x < f.w - (top ? 3 : 0); x += 3) if ((f.d[(ptrdiff_t)y * f.span + x] & 0xFFFFFF) != c) return false;
  return true;
}
static bool saveBoth(const px_t *d, int w, int h, const char *big, const char *small)      // the two sizes of a preview
{
  for (int i = 0; i < 2; i++) {
    const int tw = std::min(w, i ? 1000 : 380);
    if (!savePng(i ? big : small, *resample(d, w, h, w, 0, 0, w, h, tw, std::max(1, (int)((double)h * tw / w + .5))))) return false;
  }
  return true;
}
const char *PPCapture(void *hwnd, const char *big, const char *small)
{
  static char out[64]; HWND h = (HWND)hwnd; RECT r;
  if (!h || !IsWindow(h)) return "nowindow";
  setScale(); GetClientRect(h, &r); const int w = r.right - r.left, hh = abs((int)(r.bottom - r.top));
  if (w < 20 || hh < 20) return "nowindow";
  LICE_SysBitmap b(w, hh); bool ok = false;
#ifdef _WIN32
  // Some old and bridged plugins leave their part of the window empty when it is asked for a picture. It looks the same
  // as a plugin that is still loading, so after a few empty pictures of one window it is copied from the screen.
  static HWND s_empty; static int s_times; const int top = (int)(34 * S);
  auto empty = [&] { return hh > top * 2 && plain(frame(&b), top); };
  ok = PrintWindow(h, b.getDC(), PW_CLIENTONLY | 2 /* PW_RENDERFULLCONTENT */) && !plain(frame(&b));
  if (ok && empty()) { s_times = s_empty == h ? s_times + 1 : 1; s_empty = h; } else s_empty = 0;
  if (!ok || s_empty && s_times > 3) {
    SetWindowPos(h, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); POINT p = { 0, 0 }; ClientToScreen(h, &p);
    bool clear = true;                                            // nothing of another window in front of it
    for (int i = 0; i < 9; i++) { const POINT q = { p.x + (int)(w * (.03 + .47 * (i % 3))), p.y + (int)(hh * (.03 + .47 * (i / 3))) }; HWND o = WindowFromPoint(q); if (!o || GetAncestor(o, GA_ROOT) != GetAncestor(h, GA_ROOT)) clear = false; }
    if (clear) { HDC d = GetDC(NULL); ok = BitBlt(b.getDC(), 0, 0, w, hh, d, p.x, p.y, SRCCOPY) && !plain(frame(&b)); ReleaseDC(NULL, d); }
  }
#else
  // Plugins draw into X11 windows of their own inside the REAPER window, so the picture is asked from the X server.
  // The libraries are the ones REAPER has already loaded.
  typedef struct { int width, height, xoffset, format; char *data; int byte_order, bitmap_unit, bitmap_bit_order, bitmap_pad, depth, bytes_per_line, bits_per_pixel; } XImageHead;
  void *gw = SWELL_GetOSWindow(h, "GdkWindow");
  unsigned long (*xid)(void *) = (unsigned long (*)(void *))dlsym(RTLD_DEFAULT, "gdk_x11_window_get_xid");
  void *(*display)() = (void *(*)())dlsym(RTLD_DEFAULT, "gdk_display_get_default"), *(*xdisplay)(void *) = (void *(*)(void *))dlsym(RTLD_DEFAULT, "gdk_x11_display_get_xdisplay");
  XImageHead *(*getImage)(void *, unsigned long, int, int, unsigned, unsigned, unsigned long, int) = (XImageHead * (*)(void *, unsigned long, int, int, unsigned, unsigned, unsigned long, int)) dlsym(RTLD_DEFAULT, "XGetImage");
  int (*xfree)(void *) = (int (*)(void *))dlsym(RTLD_DEFAULT, "XFree");
  void (*push)() = (void (*)())dlsym(RTLD_DEFAULT, "gdk_error_trap_push"); int (*pop)() = (int (*)())dlsym(RTLD_DEFAULT, "gdk_error_trap_pop");
  void *dp = display ? display() : 0;
  if (gw && xid && dp && xdisplay && getImage && push && pop) {
    push(); XImageHead *im = getImage(xdisplay(dp), xid(gw), 0, 0, w, hh, ~0UL, 2 /* ZPixmap */); const int err = pop();
    if (im && !err && im->bits_per_pixel == 32) {
      const Frame f = frame(&b); for (int y = 0; y < hh; y++) memcpy(f.d + (ptrdiff_t)y * f.span, im->data + (size_t)y * im->bytes_per_line, w * 4);
      ok = !plain(f);
    }
    if (im && xfree) { free(im->data); xfree(im); }
  }
  if (!ok) { HDC d = GetDC(h); if (d) { BitBlt(b.getDC(), 0, 0, w, hh, d, 0, 0, SRCCOPY); ReleaseDC(h, d); ok = !plain(frame(&b)); } }
#endif
  if (!ok) return "fail";
  const int strip = (int)(34 * S); if (hh > strip * 2 && plain(frame(&b), strip)) return "blank";       // only REAPER's own strip so far: the plugin is still loading
  const Frame f = frame(&b); std::vector<px_t> t((size_t)w * hh); for (int y = 0; y < hh; y++) memcpy(&t[(size_t)y * w], f.d + (ptrdiff_t)y * f.span, w * 4);
  if (!saveBoth(t.data(), w, hh, big, small)) return "fail";
  snprintf(out, sizeof(out), "ok %d %d", (int)(w / S + .5), (int)(hh / S + .5)); return out;
}

const char *PPCaptureBridged(const char *name, int any, const char *big, const char *small)
{
#ifdef _WIN32
  struct Find { str name; std::vector<HWND> named, all; } q;
  auto low = [](str t) { for (char &c : t) if (c >= 'A' && c <= 'Z') c += 32; return t; };
  q.name = low(name ? name : "");
  EnumWindows([](HWND h, LPARAM p) -> BOOL {
    Find &q = *(Find *)p; DWORD pid = 0; GetWindowThreadProcessId(h, &pid);
    if (!IsWindowVisible(h) || IsIconic(h) || pid == GetCurrentProcessId()) return TRUE;
    RECT r; GetClientRect(h, &r); if (r.right < 60 || r.bottom < 40) return TRUE;
    HANDLE pr = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid); if (!pr) return TRUE;
    char exe[2048] = ""; DWORD n = sizeof(exe) - 1; const bool ok = QueryFullProcessImageNameA(pr, 0, exe, &n); CloseHandle(pr); if (!ok) return TRUE;
    const char *file = strrchr(exe, '\\'); if (_strnicmp(file ? file + 1 : exe, "reaper_host", 11)) return TRUE;      // reaper_host32.exe, reaper_host64.exe
    char t[512] = ""; GetWindowTextA(h, t, sizeof(t)); str title = t; for (char &c : title) if (c >= 'A' && c <= 'Z') c += 32;
    q.all.push_back(h); if (!q.name.empty() && title.find(q.name) != str::npos) q.named.push_back(h);
    return TRUE;
  }, (LPARAM)&q);
  HWND h = !q.named.empty() ? q.named[0] : any && q.all.size() == 1 ? q.all[0] : 0;
  return !h ? "nowindow" : !big || !*big ? "found" : PPCapture((void *)h, big, small);
#else
  return "nowindow";
#endif
}

const char *PPSetPicture(const char *file, const char *big, const char *small)
{
  static char out[64]; int w = 0, h = 0; std::vector<px_t> t;
  auto over = [](int r, int g, int b, int a) { const int k = 41 * (255 - a); return px_t(0xFF000000u | ((r * a + k) / 255) << 16 | ((g * a + k) / 255) << 8 | (b * a + k) / 255); };      // on dark grey
#ifdef _WIN32
  using namespace Gdiplus; wchar_t name[4096]; if (!MultiByteToWideChar(CP_UTF8, 0, file, -1, name, 4096)) return "fail";
  GdiplusStartupInput in; ULONG_PTR token = 0; if (GdiplusStartup(&token, &in, NULL) != Ok) return "fail";
  {
    Bitmap img(name);
    if (img.GetLastStatus() == Ok) {
      w = img.GetWidth(); h = img.GetHeight(); Rect r(0, 0, w, h); BitmapData d;
      if (w >= 8 && h >= 8 && w <= 16384 && h <= 16384 && img.LockBits(&r, ImageLockModeRead, PixelFormat32bppARGB, &d) == Ok) {
        t.resize((size_t)w * h);
        for (int y = 0; y < h; y++) { const px_t *p = (const px_t *)((const char *)d.Scan0 + (ptrdiff_t)y * d.Stride); for (int x = 0; x < w; x++) t[(size_t)y * w + x] = over(p[x] >> 16 & 255, p[x] >> 8 & 255, p[x] & 255, p[x] >> 24); }
        img.UnlockBits(&d);
      }
    }
  }
  GdiplusShutdown(token);
#else
  // gdk-pixbuf comes with GTK, which REAPER has already loaded
  #define GDK(ret, fn, args) ret (*fn) args = (ret (*) args)dlsym(RTLD_DEFAULT, #fn); if (!fn) fn = (ret (*) args)(lib ? dlsym(lib, #fn) : 0)
  static void *lib = dlopen("libgdk_pixbuf-2.0.so.0", RTLD_LAZY);
  GDK(void *, gdk_pixbuf_new_from_file, (const char *, void **)); GDK(int, gdk_pixbuf_get_width, (void *)); GDK(int, gdk_pixbuf_get_height, (void *)); GDK(int, gdk_pixbuf_get_rowstride, (void *));
  GDK(int, gdk_pixbuf_get_n_channels, (void *)); GDK(unsigned char *, gdk_pixbuf_get_pixels, (void *)); GDK(void, g_object_unref, (void *));
  #undef GDK
  if (gdk_pixbuf_new_from_file && gdk_pixbuf_get_width && gdk_pixbuf_get_height && gdk_pixbuf_get_rowstride && gdk_pixbuf_get_n_channels && gdk_pixbuf_get_pixels && g_object_unref) {
    if (void *b = gdk_pixbuf_new_from_file(file, 0)) {
      w = gdk_pixbuf_get_width(b); h = gdk_pixbuf_get_height(b); const int span = gdk_pixbuf_get_rowstride(b), n = gdk_pixbuf_get_n_channels(b); const unsigned char *d = gdk_pixbuf_get_pixels(b);
      if (d && w >= 8 && h >= 8 && w <= 16384 && h <= 16384 && n >= 3) {
        t.resize((size_t)w * h);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) { const unsigned char *p = d + (size_t)y * span + x * n; t[(size_t)y * w + x] = over(p[0], p[1], p[2], n > 3 ? p[3] : 255); }
      }
      g_object_unref(b);
    }
  }
#endif
  if (t.empty() || !saveBoth(t.data(), w, h, big, small)) return "fail";
  snprintf(out, sizeof(out), "ok %d %d", w, h); return out;
}

// ------------------------------------------------------------------ FX chain windows
enum { kAdd = 1075, kRemove = 1058, kList = 1076, kPick = 58211, kSearch = 1138, kSearchMenu = 1139 };        // REAPER's own control numbers in an FX chain and in the FX browser
static PPHost g_host;
struct ChainButton { HWND chain, wnd; bool hot, down; };
static std::vector<ChainButton> g_buttons;
static std::map<HWND, WNDPROC> g_chains;                        // FX chains whose messages pass through chainProc, and their own procedure

static bool isChain(HWND h)
{
  if (!GetDlgItem(h, kAdd) || !GetDlgItem(h, kRemove)) return false;
  HWND l = GetDlgItem(h, kList); char c[64] = ""; if (l) GetClassName(l, c, sizeof(c));
  return l && !strcmp(c, "SysListView32");
}
static void eachChain(HWND h, int depth, const std::function<void(HWND)> &f)
{
  if (!h || depth > 5 || !IsWindowVisible(h)) return;
  if (isChain(h)) { f(h); return; }
  for (HWND c = GetWindow(h, GW_CHILD); c; c = GetWindow(c, GW_HWNDNEXT)) eachChain(c, depth + 1, f);
}
static bool isBrowser(HWND h)                                   // the FX browser: search field, its menu, a tree and a list
{
  if (!GetDlgItem(h, kSearch) || !GetDlgItem(h, kSearchMenu) || !GetDlgItem(h, IDOK) || !GetDlgItem(h, IDCANCEL)) return false;
  bool tree = false, list = false; char c[64];
  for (HWND k = GetWindow(h, GW_CHILD); k; k = GetWindow(k, GW_HWNDNEXT)) { c[0] = 0; GetClassName(k, c, sizeof(c)); if (!strcmp(c, "SysTreeView32")) tree = true; if (!strcmp(c, "SysListView32")) list = true; }
  return tree && list;
}
static HWND findBrowser(HWND h, int depth)
{
  if (!h || depth > 4) return 0;
  if (isBrowser(h)) return h;
  for (HWND c = GetWindow(h, GW_CHILD); c; c = GetWindow(c, GW_HWNDNEXT)) if (HWND b = findBrowser(c, depth + 1)) return b;
  return 0;
}
static std::vector<HWND> topWindows()
{
  std::vector<HWND> t;
#ifdef _WIN32
  EnumThreadWindows(GetCurrentThreadId(), [](HWND h, LPARAM p) -> BOOL { ((std::vector<HWND> *)p)->push_back(h); return TRUE; }, (LPARAM)&t);
#else
  EnumWindows([](HWND h, LPARAM p) -> BOOL { ((std::vector<HWND> *)p)->push_back(h); return TRUE; }, (LPARAM)&t);
#endif
  return t;
}
void *PPFindBrowser() { for (HWND w : topWindows()) if (HWND b = findBrowser(w, 0)) return (void *)b; return 0; }
static LRESULT WINAPI buttonProc(HWND h, UINT msg, WPARAM w, LPARAM l)
{
  ChainButton *b = nullptr; for (ChainButton &c : g_buttons) if (c.wnd == h) b = &c;
  switch (msg) {
    case WM_ERASEBKGND: return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps; HDC dc = BeginPaint(h, &ps); if (!dc) return 0;
      RECT r; GetClientRect(h, &r);
      COLORREF face = GetSysColor(COLOR_3DFACE), line = GetSysColor(COLOR_3DSHADOW), text = GetSysColor(COLOR_BTNTEXT); HFONT ft = 0;
#ifdef _WIN32
      if (b) {                                                  // looks like its neighbours, whatever theme REAPER uses
        HWND a = GetDlgItem(b->chain, kAdd); HDC d = GetDC(a); RECT q; GetClientRect(a, &q);
        const COLORREF c = GetPixel(d, 5, 4), e = GetPixel(d, q.right / 2, 1); ReleaseDC(a, d);
        if (c != CLR_INVALID) { face = c; const int lum = (GetRValue(c) * 3 + GetGValue(c) * 6 + GetBValue(c)) / 10; text = lum > 128 ? RGB(0, 0, 0) : RGB(235, 235, 235); const int far_ = e == CLR_INVALID ? 0 : abs((int)GetRValue(e) - (int)GetRValue(c)) + abs((int)GetGValue(e) - (int)GetGValue(c)); line = far_ > 24 ? e : lum > 128 ? RGB(173, 173, 173) : RGB(100, 100, 100); }
        ft = (HFONT)SendMessage(a, WM_GETFONT, 0, 0);
      }
#endif
      if (b && (b->hot || b->down)) { const int k = b->down ? -14 : 14; auto c = [&](int x) { return std::max(0, std::min(255, x + k)); }; face = RGB(c(GetRValue(face)), c(GetGValue(face)), c(GetBValue(face))); }
      HBRUSH br = CreateSolidBrush(line); FillRect(dc, &r, br); DeleteObject(br);
      RECT i = { r.left + 1, r.top + 1, r.right - 1, r.bottom - 1 }; br = CreateSolidBrush(face); FillRect(dc, &i, br); DeleteObject(br);
      HGDIOBJ of = 0; if (ft) of = SelectObject(dc, ft);
#ifndef _WIN32
      static HFONT mine; static int size; const int px = std::max(9, (int)((r.bottom - r.top) * .52)); if (!mine || size != px) { if (mine) DeleteObject(mine); mine = CreateFont(-px, 0, 0, 0, 400, 0, 0, 0, 0, 0, 0, 0, 0, "Arial"); size = px; } of = SelectObject(dc, mine);
#endif
      SetTextColor(dc, text); SetBkMode(dc, TRANSPARENT); DrawText(dc, "Picker", -1, &r, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      if (of) SelectObject(dc, of);
      EndPaint(h, &ps); return 0; }
    case WM_LBUTTONDOWN: case WM_LBUTTONDBLCLK: if (b) { b->down = true; SetCapture(h); InvalidateRect(h, NULL, FALSE); } return 0;
    case WM_LBUTTONUP: if (b && b->down) {
      b->down = false; if (GetCapture() == h) ReleaseCapture(); InvalidateRect(h, NULL, FALSE);
      RECT r; GetClientRect(h, &r); POINT p = { GET_X_LPARAM(l), GET_Y_LPARAM(l) };
      if (PtInRect(&r, p) && g_host.open) { char t[1024] = ""; GetWindowText(b->chain, t, sizeof(t)); g_host.open(t); } }
      return 0;
    case WM_DESTROY: g_buttons.erase(std::remove_if(g_buttons.begin(), g_buttons.end(), [h](const ChainButton &c) { return c.wnd == h; }), g_buttons.end()); return 0;
  }
  return DefWindowProc(h, msg, w, l);
}
static LRESULT callOld(WNDPROC p, HWND h, UINT msg, WPARAM w, LPARAM l)
{
#ifdef _WIN32
  return IsWindowUnicode(h) ? CallWindowProcW(p, h, msg, w, l) : CallWindowProcA(p, h, msg, w, l);
#else
  return p(h, msg, w, l);
#endif
}
static WNDPROC setProc(HWND h, WNDPROC p)
{
#ifdef _WIN32
  return (WNDPROC)(IsWindowUnicode(h) ? SetWindowLongPtrW(h, GWLP_WNDPROC, (LONG_PTR)p) : SetWindowLongPtrA(h, GWLP_WNDPROC, (LONG_PTR)p));
#else
  return (WNDPROC)SetWindowLong(h, GWL_WNDPROC, (LONG_PTR)p);
#endif
}
// Setting "Replace Add": a click on the button opens the picker. With Alt or Ctrl held, and for the A key (it sends no button), REAPER's own browser opens.
static LRESULT WINAPI chainProc(HWND h, UINT msg, WPARAM w, LPARAM l)
{
  auto i = g_chains.find(h);
  if (i == g_chains.end()) return DefWindowProc(h, msg, w, l);
  const WNDPROC old = i->second;
  if (msg == WM_COMMAND && LOWORD(w) == kAdd && HIWORD(w) == BN_CLICKED && l && (HWND)l == GetDlgItem(h, kAdd) && g_host.mode() == PP_REPLACE && !((GetAsyncKeyState(VK_MENU) | GetAsyncKeyState(VK_CONTROL)) & 0x8000)) {
    char t[1024] = ""; GetWindowText(h, t, sizeof(t)); g_host.open(t); return 0; }
#ifdef _WIN32
  const UINT last = WM_NCDESTROY;
#else
  const UINT last = WM_DESTROY;
#endif
  if (msg == last) { g_chains.erase(i); setProc(h, old); }
  return callOld(old, h, msg, w, l);
}
static void giveBackChains()
{
  for (auto &c : g_chains) if (IsWindow(c.first)) {
#ifdef _WIN32
    const WNDPROC now_ = (WNDPROC)(IsWindowUnicode(c.first) ? GetWindowLongPtrW(c.first, GWLP_WNDPROC) : GetWindowLongPtrA(c.first, GWLP_WNDPROC));
#else
    const WNDPROC now_ = (WNDPROC)GetWindowLong(c.first, GWL_WNDPROC);
#endif
    if (now_ == chainProc) setProc(c.first, c.second);
  }
  g_chains.clear();
}
static void placeButton(ChainButton &b)
{
  HWND rem = GetDlgItem(b.chain, kRemove), list = GetDlgItem(b.chain, kList); if (!rem) return;
  RECT r, l, m; GetWindowRect(rem, &r); GetWindowRect(list, &l); GetWindowRect(b.wnd, &m);
  POINT p = { r.right, std::min(r.top, r.bottom) }; ScreenToClient(b.chain, &p);
  const int h = abs((int)(r.bottom - r.top)), w = (int)(h * 1.96), gap = std::max(2, h / 6);
  POINT c = { m.left, std::min(m.top, m.bottom) }; ScreenToClient(b.chain, &c);
  if (c.x != p.x + gap || c.y != p.y || m.right - m.left != w || abs((int)(m.bottom - m.top)) != h) SetWindowPos(b.wnd, HWND_TOP, p.x + gap, p.y, w, h, SWP_NOACTIVATE);
  const bool show = r.right + gap + w <= l.right + 2;           // no room: the list was made very narrow
  if (show != !!(GetWindowLong(b.wnd, GWL_STYLE) & WS_VISIBLE)) ShowWindow(b.wnd, show ? SW_SHOWNA : SW_HIDE);
}
// A press of the mouse on an FX button or an empty slot is remembered. When REAPER answers it with its FX browser, that is closed and the picker opens.
static HWND floating(HWND b) { return b && IsWindow(b) && IsWindowVisible(b) && !(GetWindowLong(b, GWL_STYLE) & WS_CHILD) ? b : NULL; }
#ifdef _WIN32
// While the setting is on, a hook for this thread sees the mouse before REAPER does. From a press on such a spot until REAPER has answered it, a second
// one sees windows before they appear: the FX browser is kept off the screen, otherwise it would flash up.
static str g_spot; static double g_spotAt, g_backAt; static HHOOK g_mouseHook, g_showHook; static HWND g_hidden; static bool g_answered; static HRESULT g_cloak = E_FAIL;
static HRESULT cloak(HWND h, BOOL on)
{
  typedef HRESULT(WINAPI * Set)(HWND, DWORD, LPCVOID, DWORD); static HMODULE m = LoadLibraryA("dwmapi.dll"); static Set set; if (m && !set) *(FARPROC *)&set = GetProcAddress(m, "DwmSetWindowAttribute");
  return set ? set(h, 13 /* DWMWA_CLOAK */, &on, sizeof(on)) : E_FAIL;
}
static void uncloak() { if (g_hidden && IsWindow(g_hidden)) cloak(g_hidden, FALSE); g_hidden = NULL; g_answered = false; }
static LRESULT CALLBACK showHook(int code, WPARAM w, LPARAM l)
{
  const CWPSTRUCT *c = (const CWPSTRUCT *)l;
  if (code == HC_ACTION && !g_spot.empty() && !g_hidden && ((c->message == WM_SHOWWINDOW && c->wParam) || (c->message == WM_WINDOWPOSCHANGING && c->lParam && (((WINDOWPOS *)c->lParam)->flags & SWP_SHOWWINDOW))) &&
      !(GetWindowLong(c->hwnd, GWL_STYLE) & WS_CHILD) && now() - g_spotAt < .7 && isBrowser(c->hwnd)) { g_hidden = c->hwnd; g_answered = false; g_cloak = cloak(g_hidden, TRUE); }
  return CallNextHookEx(NULL, code, w, l);
}
static LRESULT CALLBACK mouseHook(int code, WPARAM w, LPARAM l)
{
  if (code == HC_ACTION) {
    if (w == WM_LBUTTONDOWN || w == WM_LBUTTONDBLCLK || w == WM_RBUTTONDOWN) {
      g_spot = ""; uncloak(); const MOUSEHOOKSTRUCT *m = (const MOUSEHOOKSTRUCT *)l;
      GUITHREADINFO g = { sizeof(g) }; const bool menu = GetGUIThreadInfo(GetCurrentThreadId(), &g) && (g.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE));      // "Add FX" in a menu is REAPER's own
      if (w != WM_RBUTTONDOWN && !menu && !g_v && g_host.slots && g_host.slots() && !((GetKeyState(VK_MENU) | GetKeyState(VK_CONTROL)) & 0x8000)) {
        const str spot = g_host.spot(m->pt.x, m->pt.y);
        if (!spot.empty() && !floating((HWND)PPFindBrowser())) { g_spot = spot; if (!g_showHook) g_showHook = SetWindowsHookExA(WH_CALLWNDPROC, showHook, NULL, GetCurrentThreadId()); }
      }
      g_spotAt = now();
    }
    else if (w == WM_LBUTTONUP) g_spotAt = now();
  }
  return CallNextHookEx(NULL, code, w, l);
}
static void slotQuit()
{
  if (g_mouseHook) UnhookWindowsHookEx(g_mouseHook); if (g_showHook) UnhookWindowsHookEx(g_showHook);
  g_mouseHook = g_showHook = NULL; g_spot = ""; uncloak();
}
static void slotTick(double t)
{
  static str due; static double dueAt;
  if (!due.empty()) { if (t >= dueAt) { const str d = due; due = ""; g_host.open(d.c_str()); } return; }
  if (!g_host.slots || !g_host.slots()) { if (g_mouseHook || g_hidden) slotQuit(); return; }
  if (!g_mouseHook) g_mouseHook = SetWindowsHookExA(WH_MOUSE, mouseHook, NULL, GetCurrentThreadId());
  if (g_hidden && g_answered && t > g_backAt) uncloak();        // closed for long enough: no fading out either
  if (g_hidden && !g_answered && g_spot.empty()) uncloak();     // another click came in between
  if (!g_spot.empty()) {
    HWND b = g_hidden ? floating(g_hidden) : floating((HWND)PPFindBrowser());
    if (b) {
      const str spot = g_spot; g_spot = ""; const bool unseen = g_hidden && SUCCEEDED(g_cloak);
      g_host.cancel((void *)b); g_answered = true; g_backAt = now() + .4;
      if (floating(b)) uncloak();                               // it did not close: leave it to the user
      else if (unseen) g_host.open(spot.c_str());
      else { due = spot; dueAt = t + .05; }                     // the picker takes a picture of the screen: first it has to be gone from there
    }
    else if (t - g_spotAt > .7 && !(GetAsyncKeyState(VK_LBUTTON) & 0x8000)) { g_spot = ""; uncloak(); }
  }
  if (g_spot.empty() && g_showHook) { UnhookWindowsHookEx(g_showHook); g_showHook = NULL; }
}
#else
static void slotQuit() {}
static void slotTick(double t)
{
  static str spot, due; static double when, dueAt; static HWND browser; static bool held, seen;
  if (!due.empty()) { if (t >= dueAt) { const str d = due; due = ""; g_host.open(d.c_str()); } return; }      // the browser is off the screen by now
  if (!g_host.slots || !g_host.slots()) { spot = ""; return; }
  const bool down = (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0, was = seen;
  if (down && !held) {
    spot = ""; POINT p; GetCursorPos(&p);
    if (!g_v && !was && !((GetAsyncKeyState(VK_MENU) | GetAsyncKeyState(VK_CONTROL)) & 0x8000)) spot = g_host.spot(p.x, p.y);
  }
  if (down) when = t;
  if (!spot.empty() && t - when > .7) spot = "";
  if (!browser || !IsWindow(browser)) browser = spot.empty() ? NULL : (HWND)PPFindBrowser();
  seen = floating(browser) != NULL; held = down;
  if (spot.empty() || !seen || was) return;
  due = spot; dueAt = t + .05; spot = ""; seen = false;
  g_host.cancel((void *)browser);
  if (floating(browser)) due = "";                              // it did not close: leave it to the user
}
#endif
void PPChainTick()                                              // called by REAPER's timer
{
  static double last; const double t = now();
  slotTick(t);
  for (ChainButton &b : g_buttons) placeButton(b);
  if (t - last < .4) return;
  last = t;
  static int mode; mode = g_host.mode ? g_host.mode() : PP_AFTER;
  if (mode != PP_AFTER) { const std::vector<ChainButton> all = g_buttons; for (const ChainButton &b : all) DestroyWindow(b.wnd); }
  if (mode == PP_OFF) return;
  const std::vector<HWND> tops = topWindows();
  for (HWND w : tops) if (w != g_wnd) eachChain(w, 0, [](HWND chain) {
    if (mode == PP_REPLACE) {                                   // stays in place when the setting changes: another extension may have hooked in after us
      if (!g_chains.count(chain)) { g_chains[chain] = NULL; g_chains[chain] = setProc(chain, chainProc); if (!g_chains[chain]) g_chains.erase(chain); }
      return;
    }
    for (ChainButton &b : g_buttons) if (b.chain == chain) return;
#ifdef _WIN32
    static ATOM cls;
    if (!cls) { WNDCLASSEXW c = { sizeof(c) }; c.lpfnWndProc = buttonProc; c.hInstance = GetModuleHandle(NULL); c.lpszClassName = L"PluginPickerButton"; c.style = CS_DBLCLKS; c.hCursor = LoadCursor(NULL, IDC_ARROW); cls = RegisterClassExW(&c); }
    HWND n = CreateWindowExW(0, L"PluginPickerButton", L"Picker", WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 10, 10, chain, (HMENU)(INT_PTR)kPick, GetModuleHandle(NULL), NULL);
#else
    HWND n = CreateDialogParam(NULL, NULL, chain, (DLGPROC)buttonProc, 0);
    if (n) SetWindowLong(n, GWL_ID, kPick);
#endif
    if (!n) return;
    g_buttons.push_back({ chain, n, false, false }); placeButton(g_buttons.back());
  });
}
void PPChainInit(const PPHost *h) { g_host = *h; }
static HWND chainOf(HWND h) { for (; h; h = GetParent(h)) if (isChain(h)) return h; return NULL; }
const char *PPChainFocused()
{
  static char t[1024]; t[0] = 0; HWND f = GetFocus();
  if (f && f == g_wnd) return t;
  HWND c = chainOf(f); if (!c) { HWND w = GetForegroundWindow(); if (w && w != g_main && isChain(w)) c = w; }
  if (c) GetWindowText(c, t, sizeof(t));
  return t;
}
// REAPER handles the shortcut itself unless a plugin has the keyboard.
bool PPChainKey(void *hwnd, unsigned int msg, WPARAM w, LPARAM l)
{
  if ((msg != WM_KEYDOWN && msg != WM_SYSKEYDOWN) || g_v || !g_host.isShortcut) return false;
  const bool mod = (PPKeyMods(l) & (FCONTROL | FALT)) != 0, fkey = w >= VK_F1 && w <= VK_F24;
  if (!mod && !fkey) return false;
  HWND h = (HWND)hwnd, c = chainOf(h); if (!c || c == h) return false;
  for (HWND p = h; p && p != c; p = GetParent(p)) { const int id = (int)GetWindowLong(p, GWL_ID); if (p != h && GetParent(p) == c && id == kList) return false; }
  char cls[64] = ""; GetClassName(h, cls, sizeof(cls)); if (!strcmp(cls, "Edit")) return false;
  long long m[3] = { (long long)msg, (long long)w, (long long)l };
  if (!g_host.isShortcut(m)) return false;
  char t[1024] = ""; GetWindowText(c, t, sizeof(t)); g_host.open(t); return true;
}

// ------------------------------------------------------------------ used by the tests
const char *PPViewDebug(const char *cmd)
{
  static str out; out = ""; const std::vector<str> f = split(cmd, '\t');
  auto arg = [&](size_t i) { return i < f.size() ? f[i] : str(); };
  if (f[0] == "scale") g_scale = atof(arg(1).c_str());
  else if (f[0] == "images") { char b[64]; snprintf(b, sizeof(b), "%d loaded", (int)g_images.size()); collect(); out = b; }
  else if (f[0] == "keys") { char b[200]; HWND h = GetFocus(), c = chainOf(h); snprintf(b, sizeof(b), "focus=%p chain=%p ctrl=%d view=%d list=%d", (void *)h, (void *)c, ctrlDown(), g_v ? 1 : 0, c && GetDlgItem(c, kList) ? 1 : 0); out = b; }
  else if (f[0] == "buttons") { for (ChainButton &b : g_buttons) { RECT r; GetWindowRect(b.wnd, &r); char t[256] = "", o[400]; GetWindowText(b.chain, t, sizeof(t)); snprintf(o, sizeof(o), "'%s' %d,%d %dx%d visible=%d\n", t, (int)r.left, (int)r.top, (int)(r.right - r.left), (int)abs((int)(r.bottom - r.top)), IsWindowVisible(b.wnd) ? 1 : 0); out += o; } }
#ifdef _WIN32
  if (f[0] == "slots") { char b[120]; snprintf(b, sizeof(b), "mouse=%d show=%d hidden=%d result=%x", g_mouseHook != 0, g_showHook != 0, g_hidden != 0, (unsigned)g_cloak); out = b; }
#endif
  if (!g_v) return out.c_str();
  View &v = *g_v;
  if (f[0] == "state") { char b[400]; snprintf(b, sizeof(b), "doc=%.0f x=%.0f size=%dx%d scale=%.2f filter=%s query=%s hover=%s tiles=%d frames=%d", v.doc, v.scroll.v, v.W, v.H, S, v.filter.c_str(), v.query.c_str(), v.hover ? v.hover->name.c_str() : "-", (int)std::count_if(v.data.items.begin(), v.data.items.end(), [](const ItemP &p) { return !!p->tile; }), v.frames); out = b; }
  else if (f[0] == "filter") choose(arg(1)); else if (f[0] == "search") type(arg(1)); else if (f[0] == "wheel") wheel(atoi(arg(1).c_str()), arg(2) == "1");
  else if (f[0] == "where") { for (ItemP &p : v.data.items) if (p->on && p->name == arg(1)) { char b[64]; snprintf(b, sizeof(b), "%d %d", (int)(p->fx + p->fw / 2 - v.scroll.v), (int)(p->fy + p->fh / 2)); out = b; } for (auto &l : v.labels) if (l.name == arg(1)) { char b[64]; snprintf(b, sizeof(b), "%d %d", (int)l.x.to, (int)l.y.to); out = b; } }
  else if (f[0] == "bench" || f[0] == "zoom") { if (f[0] == "zoom") v.benchZoom = true; if (v.benchTo <= 0 && v.benchText.empty()) { v.frames = 0; v.worst = v.drawT = v.showT = 0; v.draws = 0; v.benchFrom = now(); v.benchTo = v.benchFrom + 2; wake(); } else { out = v.benchText; if (v.benchTo <= 0) v.benchText = ""; } }
  else if (f[0] == "shot") { const Frame q = frame(v.fb.get()); savePng(arg(1).c_str(), q.w, q.h, [&](int y) { return q.d + (ptrdiff_t)y * q.span; }); }
  return out.c_str();
}
