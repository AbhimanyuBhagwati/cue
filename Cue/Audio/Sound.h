#ifndef SOUND_H
#define SOUND_H
#include <stdbool.h>
#include <stdint.h>

// Everything that happens to the sound between the decoder and the phone's own effects. One thread writes decoded music
// into a ring; the audio thread takes it out, applies the equalizer and the other effects and never waits, locks or allocates.

#define SOUND_BANDS 10
#define SOUND_SCOPE 4096

typedef struct Sound Sound;

Sound *sound_make(double rate, uint32_t frames);     // the ring holds at least so many frames
void sound_free(Sound *);
double sound_rate(const Sound *);

// The writing side: one thread at a time.
uint32_t sound_room(Sound *);                        // frames that fit now
void sound_write(Sound *, const float *l, const float *r, uint32_t n);
uint64_t sound_written(Sound *);                     // frames written since the start; only ever counts what is still wanted
bool sound_rewind(Sound *, uint64_t to);             // forget what was written after `to`; false when it is about to be heard
void sound_drop(Sound *);                            // forget everything not yet heard, with a short fade; waits for that
void sound_live(Sound *, bool on);                   // whether the audio thread comes by: only then is there anything to wait for

// The listening side.
void sound_render(Sound *, float *l, float *r, uint32_t n);  // the audio thread
uint64_t sound_played(Sound *);                      // frames taken out since the start
void sound_play(Sound *, bool on, double fade);      // starts or stops with a fade of so many seconds
bool sound_silent(Sound *);                          // stopped, and the fade is over

// The effects. Each glides to its new value. `bands` are the gains of the filters themselves, in dB.
typedef struct {
    float bands[SOUND_BANDS];
    float bass;      // a low shelf, dB
    float level;     // dB, room for what the bands add
    float width;     // 0 mono, 1 as recorded, 2 twice as wide
    float around;    // 0 to 1: the music circles the head
} SoundShape;
void sound_shape(Sound *, const SoundShape *);
void sound_scope(Sound *, float *out, uint32_t n);   // the newest n frames heard, both sides together, for the picture

// How much a filter with this gain does at this frequency, in dB. Band 0 to 9, or SOUND_BANDS for the bass shelf.
double sound_response(int band, double gain, double frequency, double rate);
extern const double sound_frequencies[SOUND_BANDS];

// Loudness as in ITU-R BS.1770: feed a whole song, then ask. LUFS, or -100 for silence.
typedef struct Loudness Loudness;
Loudness *loudness_make(double rate);
void loudness_add(Loudness *, const float *l, const float *r, uint32_t n);
double loudness_result(Loudness *);
void loudness_free(Loudness *);

#endif
