#include "Sound.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define FILTERS (SOUND_BANDS + 1)
#define STEP 32          // the effects move once in so many frames
#define DELAY 256        // more than the longest way round the head at 192 kHz

const double sound_frequencies[SOUND_BANDS] = {32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};
static const double bandQ = 1.4142135623730951, shelfFrequency = 95, shelfQ = 0.7071067811865476;

typedef struct { double b0, b1, b2, a1, a2; } Filter;
typedef struct { double s1, s2; } Memory;

struct Sound {
    double rate;
    uint32_t mask;
    float *ring[2];
    _Atomic uint64_t written, played;
    _Atomic int drop;                    // 0 nothing, 1 asked for, 2 done by the writer, 3 done by the audio thread
    _Atomic int on;
    _Atomic float fade;                  // what one frame adds to the volume
    _Atomic int silent;
    _Atomic int live;                    // the engine is running
    _Atomic float target[FILTERS + 3];   // bands, bass, level, width, around

    // Only the audio thread touches what follows.
    float now[FILTERS + 3];
    float volume, edge;                  // for starting and stopping; for places where the music was cut
    Filter filter[FILTERS];
    Memory memory[FILTERS][2];
    double gain;
    double angle, turn;
    float delay[2][DELAY];
    uint32_t delayAt;
    double shade[2], back[2];

    _Atomic float scope[SOUND_SCOPE];
    _Atomic uint32_t scopeAt;
};

enum { BASS = SOUND_BANDS, LEVEL, WIDTH, AROUND };

static Filter peak(double f, double q, double gain, double rate) {
    f = fmin(f, rate * 0.45);
    double A = pow(10, gain / 40), w = 2 * M_PI * f / rate, a = sin(w) / (2 * q), c = cos(w), n = 1 + a / A;
    return (Filter){(1 + a * A) / n, -2 * c / n, (1 - a * A) / n, -2 * c / n, (1 - a / A) / n};
}
static Filter lowShelf(double f, double q, double gain, double rate) {
    double A = pow(10, gain / 40), w = 2 * M_PI * f / rate, c = cos(w), a = sin(w) / (2 * q), r = 2 * sqrt(A) * a;
    double n = (A + 1) + (A - 1) * c + r;
    return (Filter){A * ((A + 1) - (A - 1) * c + r) / n, 2 * A * ((A - 1) - (A + 1) * c) / n, A * ((A + 1) - (A - 1) * c - r) / n,
                    -2 * ((A - 1) + (A + 1) * c) / n, ((A + 1) + (A - 1) * c - r) / n};
}
static Filter filterFor(int i, double gain, double rate) {
    return i < SOUND_BANDS ? peak(sound_frequencies[i], bandQ, gain, rate) : lowShelf(shelfFrequency, shelfQ, gain, rate);
}
static double strength(Filter f, double frequency, double rate) {
    double w = 2 * M_PI * frequency / rate, c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w);
    double br = f.b0 + f.b1 * c1 + f.b2 * c2, bi = f.b1 * s1 + f.b2 * s2, ar = 1 + f.a1 * c1 + f.a2 * c2, ai = f.a1 * s1 + f.a2 * s2;
    return 10 * log10((br * br + bi * bi) / (ar * ar + ai * ai));
}
double sound_response(int band, double gain, double frequency, double rate) {
    return gain == 0 ? 0 : strength(filterFor(band, gain, rate), frequency, rate);
}

Sound *sound_make(double rate, uint32_t frames) {
    Sound *s = calloc(1, sizeof(Sound));
    uint32_t size = 1024;
    while (size < frames) size *= 2;
    s->rate = rate;
    s->mask = size - 1;
    for (int c = 0; c < 2; c++) s->ring[c] = calloc(size, sizeof(float));
    atomic_store(&s->silent, 1);
    atomic_store(&s->fade, 1.0f);
    atomic_store(&s->target[WIDTH], 1.0f);
    s->now[WIDTH] = 1;
    s->gain = 1;
    return s;
}
void sound_free(Sound *s) {
    if (!s) return;
    free(s->ring[0]);
    free(s->ring[1]);
    free(s);
}
double sound_rate(const Sound *s) { return s->rate; }

uint64_t sound_written(Sound *s) { return atomic_load_explicit(&s->written, memory_order_relaxed); }
uint64_t sound_played(Sound *s) { return atomic_load_explicit(&s->played, memory_order_acquire); }
uint32_t sound_room(Sound *s) { return s->mask + 1 - (uint32_t)(sound_written(s) - sound_played(s)); }

void sound_write(Sound *s, const float *l, const float *r, uint32_t n) {
    uint64_t w = sound_written(s);
    uint32_t at = (uint32_t)w & s->mask, first = s->mask + 1 - at;
    if (first > n) first = n;
    memcpy(s->ring[0] + at, l, first * sizeof(float));
    memcpy(s->ring[1] + at, r, first * sizeof(float));
    memcpy(s->ring[0], l + first, (n - first) * sizeof(float));
    memcpy(s->ring[1], r + first, (n - first) * sizeof(float));
    atomic_store_explicit(&s->written, w + n, memory_order_release);
}

bool sound_rewind(Sound *s, uint64_t to) {
    uint64_t w = sound_written(s);
    if (to >= w) return true;
    // The audio thread may be about to take one block. Two of the largest it asks for, and nothing it holds changes.
    if (to < sound_played(s) + 8192) return false;
    atomic_store_explicit(&s->written, to, memory_order_release);
    return true;
}

void sound_live(Sound *s, bool on) { atomic_store(&s->live, on); }

void sound_drop(Sound *s) {
    if (sound_written(s) == sound_played(s)) return;
    atomic_store(&s->drop, 1);
    // With the screen off the audio thread comes by only every 85 ms or so, and the fade may take two rounds.
    for (int i = 0; i < 150 && atomic_load(&s->live) && atomic_load(&s->drop) != 0; i++) usleep(2000);
    if (atomic_load(&s->drop) == 0) return;
    atomic_store(&s->drop, 2);           // from here on it gives silence and touches nothing
    atomic_store(&s->played, sound_written(s));
    atomic_store(&s->drop, 0);
}

void sound_play(Sound *s, bool on, double fade) {
    atomic_store(&s->fade, (float)(1.0 / fmax(1, fade * s->rate)));
    if (on) atomic_store(&s->silent, 0);
    atomic_store(&s->on, on);
}
bool sound_silent(Sound *s) { return atomic_load(&s->silent) && !atomic_load(&s->on); }

void sound_shape(Sound *s, const SoundShape *p) {
    for (int i = 0; i < SOUND_BANDS; i++) atomic_store_explicit(&s->target[i], p->bands[i], memory_order_relaxed);
    atomic_store_explicit(&s->target[BASS], p->bass, memory_order_relaxed);
    atomic_store_explicit(&s->target[LEVEL], p->level, memory_order_relaxed);
    atomic_store_explicit(&s->target[WIDTH], p->width, memory_order_relaxed);
    atomic_store_explicit(&s->target[AROUND], p->around, memory_order_relaxed);
}

// Music that circles the head: one ear hears it later, softer and duller than the other, and from behind it is duller for both.
static void circle(Sound *s, float *l, float *r, uint32_t n, float amount) {
    double k = 1 - exp(-2 * M_PI * 2200 / s->rate), kb = 1 - exp(-2 * M_PI * 5200 / s->rate), longest = 0.00064 * s->rate;
    for (uint32_t i = 0; i < n; i++) {
        double side = sin(s->angle) * amount, behind = fmax(0, -cos(s->angle)) * amount;
        s->angle += s->turn;
        float a = l[i], b = r[i], mix = 0.35f * amount;
        s->delay[0][s->delayAt] = a * (1 - mix) + b * mix;
        s->delay[1][s->delayAt] = b * (1 - mix) + a * mix;
        for (int c = 0; c < 2; c++) {
            double far = c == 0 ? fmax(0, side) : fmax(0, -side), near = c == 0 ? fmax(0, -side) : fmax(0, side);
            double late = far * longest;
            uint32_t whole = (uint32_t)late;
            double part = late - whole;
            double x = s->delay[c][(s->delayAt - whole) & (DELAY - 1)] * (1 - part) + s->delay[c][(s->delayAt - whole - 1) & (DELAY - 1)] * part;
            s->shade[c] += k * (x - s->shade[c]);
            x += far * 0.75 * (s->shade[c] - x);
            s->back[c] += kb * (x - s->back[c]);
            x += behind * 0.6 * (s->back[c] - x);
            x *= 1 - 0.55 * far + 0.12 * near;
            if (c == 0) l[i] = (float)x; else r[i] = (float)x;
        }
        s->delayAt = (s->delayAt + 1) & (DELAY - 1);
    }
    if (s->angle > 2 * M_PI) s->angle -= 2 * M_PI;
}

static void effects(Sound *s, float *l, float *r, uint32_t n) {
    float glide = (float)(1 - exp(-(double)n / (0.025 * s->rate)));
    for (int i = 0; i < FILTERS + 3; i++) {
        float to = atomic_load_explicit(&s->target[i], memory_order_relaxed), d = to - s->now[i];
        if (d == 0) continue;
        s->now[i] = fabsf(d) < 0.002f ? to : s->now[i] + d * glide;
        if (i < FILTERS) {
            if (s->now[i] == 0) memset(s->memory[i], 0, sizeof s->memory[i]);
            else s->filter[i] = filterFor(i, s->now[i], s->rate);
        }
    }
    for (int i = 0; i < FILTERS; i++) {
        if (s->now[i] == 0) continue;
        Filter f = s->filter[i];
        for (int c = 0; c < 2; c++) {
            float *x = c == 0 ? l : r;
            Memory m = s->memory[i][c];
            for (uint32_t k = 0; k < n; k++) {
                double in = x[k], out = f.b0 * in + m.s1;
                m.s1 = f.b1 * in - f.a1 * out + m.s2;
                m.s2 = f.b2 * in - f.a2 * out;
                x[k] = (float)out;
            }
            if (fabs(m.s1) < 1e-18) m.s1 = 0;
            if (fabs(m.s2) < 1e-18) m.s2 = 0;
            s->memory[i][c] = m;
        }
    }
    double gain = s->now[LEVEL] == 0 ? 1 : pow(10, s->now[LEVEL] / 20);
    if (gain != 1 || s->gain != 1) {
        double g = s->gain, d = (gain - g) / n;
        for (uint32_t k = 0; k < n; k++) { g += d; l[k] = (float)(l[k] * g); r[k] = (float)(r[k] * g); }
        s->gain = gain;
    }
    if (s->now[WIDTH] != 1) {
        // Wider takes from the middle what it gives to the sides, so that it does not simply get louder.
        float w = s->now[WIDTH], even = w > 1 ? 1 / sqrtf((1 + w * w * 0.5f) / 1.5f) : 1;
        for (uint32_t k = 0; k < n; k++) {
            float m = (l[k] + r[k]) * 0.5f * even, d = (l[k] - r[k]) * 0.5f * w * even;
            l[k] = m + d;
            r[k] = m - d;
        }
    }
    if (s->now[AROUND] != 0) circle(s, l, r, n, s->now[AROUND]);
    else { s->angle = 0; s->shade[0] = s->shade[1] = s->back[0] = s->back[1] = 0; memset(s->delay, 0, sizeof s->delay); }
}

void sound_render(Sound *s, float *l, float *r, uint32_t n) {
    memset(l, 0, n * sizeof(float));
    memset(r, 0, n * sizeof(float));
    s->turn = 2 * M_PI / (9 * s->rate);

    int asked = 1, drop = atomic_load(&s->drop);
    if (drop == 1 && atomic_compare_exchange_strong(&s->drop, &asked, 3)) drop = 3;
    if (drop == 2) return;
    int on = atomic_load(&s->on);
    if (!on && s->volume <= 0) {
        if (drop == 3) {
            atomic_store(&s->played, atomic_load_explicit(&s->written, memory_order_acquire));
            s->edge = 0;
            atomic_store(&s->drop, 0);
        }
        atomic_store(&s->silent, 1);
        return;
    }

    uint64_t p = atomic_load_explicit(&s->played, memory_order_relaxed), w = atomic_load_explicit(&s->written, memory_order_acquire);
    uint32_t have = w > p ? (w - p > n ? n : (uint32_t)(w - p)) : 0, at = (uint32_t)p & s->mask, first = s->mask + 1 - at;
    if (first > have) first = have;
    memcpy(l, s->ring[0] + at, first * sizeof(float));
    memcpy(r, s->ring[1] + at, first * sizeof(float));
    memcpy(l + first, s->ring[0], (have - first) * sizeof(float));
    memcpy(r + first, s->ring[1], (have - first) * sizeof(float));

    float step = atomic_load(&s->fade), cut = (float)(1 / (0.008 * s->rate));
    uint32_t used = have;
    for (uint32_t i = 0; i < have; i++) {
        s->volume = on ? fminf(1, s->volume + step) : fmaxf(0, s->volume - step);
        s->edge = drop == 3 ? fmaxf(0, s->edge - cut) : fminf(1, s->edge + cut);
        if (s->volume != 1 || s->edge != 1) {
            // Straight in numbers sounds like a jump at the quiet end. Squared, it does not.
            float v = s->volume * s->volume * s->edge * s->edge;
            l[i] *= v;
            r[i] *= v;
        }
        if (!on && s->volume <= 0) { used = i + 1; break; }
    }
    if (used < have) { memset(l + used, 0, (have - used) * sizeof(float)); memset(r + used, 0, (have - used) * sizeof(float)); }
    if (have < n) s->edge = 0;
    if (!on && have == 0) s->volume = 0;

    if (drop == 3 && (s->edge <= 0 || have == 0 || used < have)) {
        s->edge = 0;
        atomic_store(&s->played, w);
        atomic_store(&s->drop, 0);
    } else atomic_store_explicit(&s->played, p + used, memory_order_release);

    for (uint32_t i = 0; i < n; i += STEP) effects(s, l + i, r + i, n - i < STEP ? n - i : STEP);

    uint32_t q = atomic_load_explicit(&s->scopeAt, memory_order_relaxed);
    for (uint32_t i = 0; i < n; i++) atomic_store_explicit(&s->scope[(q + i) & (SOUND_SCOPE - 1)], (l[i] + r[i]) * 0.5f, memory_order_relaxed);
    atomic_store_explicit(&s->scopeAt, q + n, memory_order_release);
}

void sound_scope(Sound *s, float *out, uint32_t n) {
    uint32_t q = atomic_load_explicit(&s->scopeAt, memory_order_acquire);
    if (n > SOUND_SCOPE) n = SOUND_SCOPE;
    for (uint32_t i = 0; i < n; i++) out[i] = atomic_load_explicit(&s->scope[(q - n + i) & (SOUND_SCOPE - 1)], memory_order_relaxed);
}

// MARK: Loudness

struct Loudness {
    double rate;
    Filter head, low;
    Memory memory[2][2];
    double sum;
    uint32_t count, hop;
    double *parts;             // the power of each tenth of a second
    size_t used, size;
};

Loudness *loudness_make(double rate) {
    Loudness *m = calloc(1, sizeof(Loudness));
    m->rate = rate;
    m->hop = (uint32_t)(rate / 10);
    // The two filters of the standard, worked out for any rate.
    double f = 1681.974450955533, G = 3.999843853973347, Q = 0.7071752369554196, K = tan(M_PI * f / rate), Vh = pow(10, G / 20), Vb = pow(Vh, 0.4996667741545416);
    double a0 = 1 + K / Q + K * K;
    m->head = (Filter){(Vh + Vb * K / Q + K * K) / a0, 2 * (K * K - Vh) / a0, (Vh - Vb * K / Q + K * K) / a0, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0};
    f = 38.13547087602444; Q = 0.5003270373238773; K = tan(M_PI * f / rate); a0 = 1 + K / Q + K * K;
    m->low = (Filter){1, -2, 1, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0};
    return m;
}
static inline double through(Filter *f, Memory *m, double x) {
    double y = f->b0 * x + m->s1;
    m->s1 = f->b1 * x - f->a1 * y + m->s2;
    m->s2 = f->b2 * x - f->a2 * y;
    return y;
}
void loudness_add(Loudness *m, const float *l, const float *r, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        double a = through(&m->low, &m->memory[1][0], through(&m->head, &m->memory[0][0], l[i]));
        double b = through(&m->low, &m->memory[1][1], through(&m->head, &m->memory[0][1], r[i]));
        m->sum += a * a + b * b;
        if (++m->count == m->hop) {
            if (m->used == m->size) m->parts = realloc(m->parts, (m->size = m->size ? m->size * 2 : 1024) * sizeof(double));
            m->parts[m->used++] = m->sum / m->hop;
            m->sum = 0;
            m->count = 0;
        }
    }
}
double loudness_result(Loudness *m) {
    if (m->used < 4) return -100;
    double limit = pow(10, (-70 + 0.691) / 10), result = 0;
    for (int pass = 0; pass < 2; pass++) {
        double sum = 0;
        size_t count = 0;
        for (size_t i = 0; i + 4 <= m->used; i++) {
            double z = (m->parts[i] + m->parts[i + 1] + m->parts[i + 2] + m->parts[i + 3]) / 4;
            if (z > limit) { sum += z; count++; }
        }
        if (!count) return -100;
        result = sum / count;
        limit = fmax(limit, result * 0.1);
    }
    return -0.691 + 10 * log10(result);
}
void loudness_free(Loudness *m) { if (m) { free(m->parts); free(m); } }
