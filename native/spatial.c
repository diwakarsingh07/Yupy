// 3D sound: binaural spatial audio for headphones, rendered in the native audio
// path so it works with mpv's trimmed ffmpeg (which only has the equalizer).
//
// The DSP upmixes stereo to virtual speakers around the listener (front left
// and right, surround left and right, and two height speakers) and convolves
// each with a head-related impulse response (HRIR) for each ear. The HRIR data
// comes from Spatial_Audio_Framework (the DSP core of SPARTA), ISC licensed:
// see spatial_hrirs.h. That gives interaural time and level differences plus
// the pinna cues that make headphones sound like a room with height, in the
// spirit of Dolby Atmos for headphones.
//
// Where the samples are processed:
//   macOS: in the post-render notify already attached to mpv's AudioUnit
//     (audio_tap.c calls ypm_spatial_process on the buffers before they play).
//   Windows: hooking IAudioRenderClient::GetBuffer / ReleaseBuffer in-process,
//     so the samples written by mpv are processed before ReleaseBuffer sends
//     them to the audio device.
//   Linux: not supported (returns 0 from ypm_spatial_install).

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__) || defined(_WIN32)
#include <stdatomic.h>
#endif

#include "spatial_hrirs.h"

#if defined(_WIN32)
#define YPM_EXPORT __declspec(dllexport)
#else
#define YPM_EXPORT __attribute__((visibility("default")))
#endif

#if defined(__APPLE__) || defined(_WIN32)
#define HIST 256 /* power of two, > YPM_HRIR_TAPS */
#define DELAY 1024

static _Atomic int32_t enabled;
static _Atomic int32_t reset_req;

// Reversed kernels so the convolution reads the history buffer contiguously.
static float kernels[YPM_HRIR_SOURCES][2][YPM_HRIR_TAPS];
static int kernels_ready;

static float hist[YPM_HRIR_SOURCES][HIST * 2];
static int hist_w;
static float side_delay[DELAY];
static int delay_w;
static float side_lp;
static double cur_rate;
static int cur_delay;
static float cur_a;

static void reset_state(void) {
  memset(hist, 0, sizeof hist);
  memset(side_delay, 0, sizeof side_delay);
  hist_w = 0;
  delay_w = 0;
  side_lp = 0;
}

static void ensure_kernels(void) {
  if (kernels_ready) return;
  for (int s = 0; s < YPM_HRIR_SOURCES; s++)
    for (int e = 0; e < 2; e++)
      for (int t = 0; t < YPM_HRIR_TAPS; t++)
        kernels[s][e][t] = ypm_hrirs[s][e][YPM_HRIR_TAPS - 1 - t];
  kernels_ready = 1;
}

static void ensure_rate(double rate) {
  if (rate == cur_rate && cur_delay > 0) return;
  cur_rate = rate;
  cur_delay = (int)(0.010 * rate);
  if (cur_delay < 1) cur_delay = 1;
  if (cur_delay >= DELAY) cur_delay = DELAY - 1;
  // One-pole split between the surround (low) and height (high) ambience.
  cur_a = 1.0f - expf(-2.0f * 3.14159265358979f * 4000.0f / (float)rate);
  reset_state();
}

/// Renders one stereo frame. [l] and [r] are the input samples; the binaural
/// output goes back into the same pointers.
static inline void process_frame(float *l, float *r) {
  const float L = *l, R = *r;
  const float mid = 0.5f * (L + R);
  const float side = 0.5f * (L - R);

  side_lp += cur_a * (side - side_lp);
  const float side_low = side_lp;
  const float side_high = side - side_low;

  // Read the delayed low ambience (before writing the new sample).
  int rd = delay_w - cur_delay;
  if (rd < 0) rd += DELAY;
  const float rear = side_delay[rd];
  side_delay[delay_w] = side_low;
  delay_w++;
  if (delay_w >= DELAY) delay_w = 0;

  // Virtual speaker feeds: FL, FR, SL, SR, HL, HR (see spatial_hrirs.h order).
  const float src[YPM_HRIR_SOURCES] = {
    0.62f * L,
    0.62f * R,
    0.50f * rear,
    -0.50f * rear,
    0.38f * side_high,
    -0.38f * side_high,
  };

  hist_w++;
  if (hist_w >= HIST) hist_w = 0;
  const int start = hist_w + HIST - (YPM_HRIR_TAPS - 1);
  for (int s = 0; s < YPM_HRIR_SOURCES; s++) {
    const float x = src[s];
    hist[s][hist_w] = x;
    hist[s][hist_w + HIST] = x;
  }

  float out_l = 0.0f, out_r = 0.0f;
  // Center: its HRIR is nearly a delay, so add it directly with the energy
  // balance of the two ears.
  out_l += 0.35f * mid * 0.74f;
  out_r += 0.35f * mid * 0.69f;

  for (int s = 0; s < YPM_HRIR_SOURCES; s++) {
    const float *buf = &hist[s][start];
    const float *hl = kernels[s][0];
    const float *hr = kernels[s][1];
    float al = 0.0f, ar = 0.0f;
    for (int t = 0; t < YPM_HRIR_TAPS; t++) {
      const float x = buf[t];
      al += hl[t] * x;
      ar += hr[t] * x;
    }
    out_l += al;
    out_r += ar;
  }

  // Safety limiter: leave normal material untouched, clamp rare peaks.
  if (out_l > 1.0f) out_l = 1.0f;
  else if (out_l < -1.0f) out_l = -1.0f;
  if (out_r > 1.0f) out_r = 1.0f;
  else if (out_r < -1.0f) out_r = -1.0f;
  *l = out_l;
  *r = out_r;
}

/// Processes float32 samples in place. [planar] is non-zero when chans[0] and
/// chans[1] are separate left/right buffers; otherwise chans[0] is an
/// interleaved buffer with [ch] channels. At least two channels are needed.
YPM_EXPORT void ypm_spatial_process(void *const *chans, int planar, uint32_t ch,
                                    uint32_t frames, double rate) {
  if (!atomic_load_explicit(&enabled, memory_order_acquire)) return;
  if (!chans || ch < 2 || frames == 0 || rate < 8000.0 || rate > 384000.0)
    return;
  if (!planar && !chans[0]) return;
  ensure_kernels();
  ensure_rate(rate);
  if (atomic_exchange_explicit(&reset_req, 0, memory_order_acq_rel))
    reset_state();

  if (planar) {
    if (!chans[0] || !chans[1]) return;
    float *l = (float *)chans[0];
    float *r = (float *)chans[1];
    for (uint32_t i = 0; i < frames; i++) process_frame(&l[i], &r[i]);
  } else {
    float *p = (float *)chans[0];
    for (uint32_t i = 0; i < frames; i++) {
      process_frame(&p[i * ch], &p[i * ch + 1]);
    }
  }
}

YPM_EXPORT void ypm_spatial_enable(int32_t on) {
  const int32_t was = atomic_exchange_explicit(&enabled, on ? 1 : 0,
                                               memory_order_acq_rel);
  if ((was != 0) != (on != 0)) atomic_store_explicit(&reset_req, 1, memory_order_release);
}

YPM_EXPORT void ypm_spatial_reset(void) {
  atomic_store_explicit(&reset_req, 1, memory_order_release);
}
#endif

#if defined(_WIN32)
// ───── Windows: hook IAudioRenderClient in mpv's WASAPI output ─────

#ifndef COBJMACROS
#define COBJMACROS
#endif
#include <windows.h>
#include <objbase.h>
#include <audioclient.h>
#include <mmdeviceapi.h>

// Spelled out so no uuid/ksuser import library is needed.
static const CLSID ypm_CLSID_MMDeviceEnumerator = {
    0xbcde0395, 0xe52f, 0x467c, {0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e}};
static const IID ypm_IID_IMMDeviceEnumerator = {
    0xa95664d2, 0x9614, 0x4f35, {0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6}};
static const IID ypm_IID_IAudioClient = {
    0x1cb9ad4c, 0xdbfa, 0x4c32, {0xb1, 0x78, 0xc2, 0xf5, 0x68, 0xa7, 0x03, 0xb2}};
static const IID ypm_IID_IAudioRenderClient = {
    0xf294acfc, 0x3146, 0x4483, {0xa7, 0xbf, 0xad, 0xdc, 0xa7, 0xc2, 0x60, 0xe2}};
// KSDATAFORMAT_SUBTYPE_IEEE_FLOAT; the PCM subtype differs only in Data1 (1).
static const GUID ypm_SUBTYPE_FLOAT = {
    0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};

typedef HRESULT(STDMETHODCALLTYPE *GetServiceFn)(IAudioClient *, REFIID, void **);
typedef HRESULT(STDMETHODCALLTYPE *GetBufferFn)(IAudioRenderClient *, UINT32, BYTE **);
typedef HRESULT(STDMETHODCALLTYPE *ReleaseBufferFn)(IAudioRenderClient *, UINT32, DWORD);

static GetServiceFn orig_get_service;
static GetBufferFn orig_get_buffer;
static ReleaseBufferFn orig_release_buffer;
static volatile LONG render_patched;
static volatile LONG installed;
static int mix_ch;
static int mix_float;
static double mix_rate;
static void *volatile last_buf;
static volatile LONG last_frames;

// Replaces one function pointer in a COM vtable. Returns 1 on success.
static int patch_slot(void **vt, int slot, void *fn, void **orig) {
  DWORD old = 0;
  if (!vt || !VirtualProtect(&vt[slot], sizeof(void *), PAGE_EXECUTE_READWRITE,
                             &old))
    return 0;
  if (orig) *orig = vt[slot];
  vt[slot] = fn;
  VirtualProtect(&vt[slot], sizeof(void *), old, &old);
  return 1;
}

static HRESULT STDMETHODCALLTYPE hook_get_buffer(IAudioRenderClient *self,
                                                 UINT32 frames, BYTE **data) {
  HRESULT hr = orig_get_buffer(self, frames, data);
  if (SUCCEEDED(hr) && data && *data) {
    InterlockedExchangePointer(&last_buf, *data);
    InterlockedExchange(&last_frames, (LONG)frames);
  }
  return hr;
}

static HRESULT STDMETHODCALLTYPE hook_release_buffer(IAudioRenderClient *self,
                                                     UINT32 frames, DWORD flags) {
  if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
    void *buf = InterlockedExchangePointer(&last_buf, NULL);
    const LONG cap = InterlockedExchange(&last_frames, 0);
    if (buf && cap > 0 && mix_float && mix_ch >= 2) {
      UINT32 n = frames > 0 && (LONG)frames <= cap ? frames : (UINT32)cap;
      void *chans[2] = {buf, NULL};
      ypm_spatial_process(chans, 0, (uint32_t)mix_ch, n, mix_rate);
    }
  }
  return orig_release_buffer(self, frames, flags);
}

static HRESULT STDMETHODCALLTYPE hook_get_service(IAudioClient *self, REFIID riid,
                                                  void **ppv) {
  HRESULT hr = orig_get_service(self, riid, ppv);
  if (SUCCEEDED(hr) && ppv && *ppv &&
      IsEqualGUID(riid, &ypm_IID_IAudioRenderClient) &&
      InterlockedCompareExchange(&render_patched, 1, 0) == 0) {
    void **vt = *(void ***)(*ppv);
    if (patch_slot(vt, 3, (void *)hook_get_buffer, (void **)&orig_get_buffer) &&
        patch_slot(vt, 4, (void *)hook_release_buffer,
                   (void **)&orig_release_buffer)) {
      // Both slots wrapped: samples now pass through the 3D sound DSP.
    } else {
      // Could not wrap the client: restore what we changed and let audio run
      // as before without 3D sound.
      if (orig_get_buffer) {
        patch_slot(vt, 3, (void *)orig_get_buffer, NULL);
        orig_get_buffer = NULL;
      }
      if (orig_release_buffer) {
        patch_slot(vt, 4, (void *)orig_release_buffer, NULL);
        orig_release_buffer = NULL;
      }
      InterlockedExchange(&render_patched, -1);
    }
    MemoryBarrier();
  }
  return hr;
}

/// Hooks mpv's WASAPI output. Call before the first track plays; safe to call
/// more than once. Returns 1 when hooked, 0 when not available (3D sound is
/// then a no-op).
YPM_EXPORT int32_t ypm_spatial_install(void) {
  if (InterlockedCompareExchange(&installed, 0, 0)) return 1;
  if (InterlockedCompareExchange(&render_patched, 0, 0) == -1) return 0;

  int ok = 0;
  IMMDeviceEnumerator *en = NULL;
  IMMDevice *dev = NULL;
  IAudioClient *client = NULL;
  WAVEFORMATEX *wf = NULL;

  if (FAILED(CoCreateInstance(&ypm_CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                              &ypm_IID_IMMDeviceEnumerator, (void **)&en)))
    goto out;
  if (FAILED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(en, eRender, eConsole,
                                                         &dev)))
    goto out;
  if (FAILED(IMMDevice_Activate(dev, &ypm_IID_IAudioClient, CLSCTX_ALL, NULL,
                                (void **)&client)))
    goto out;
  if (FAILED(IAudioClient_GetMixFormat(client, &wf))) goto out;

  mix_ch = wf->nChannels;
  mix_rate = wf->nSamplesPerSec;
  mix_float = wf->wFormatTag == WAVE_FORMAT_IEEE_FLOAT;
  if (wf->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
    const WAVEFORMATEXTENSIBLE *x = (const WAVEFORMATEXTENSIBLE *)wf;
    mix_float = IsEqualGUID(&x->SubFormat, &ypm_SUBTYPE_FLOAT) != 0;
  }
  if (!mix_float || mix_ch < 2) goto out;

  void **vt = *(void ***)client;
  ok = patch_slot(vt, 14, (void *)hook_get_service, (void **)&orig_get_service);

out:
  if (wf) CoTaskMemFree(wf);
  if (client) IAudioClient_Release(client);
  if (dev) IMMDevice_Release(dev);
  if (en) IMMDeviceEnumerator_Release(en);
  if (!ok) {
    mix_ch = 0;
    mix_float = 0;
  } else {
    InterlockedExchange(&installed, 1);
  }
  return ok;
}

#elif defined(__APPLE__)
// On macOS the audio tap (native/audio_tap.c) calls ypm_spatial_process from
// its existing AudioUnit render notify; nothing else to install.
YPM_EXPORT int32_t ypm_spatial_install(void) { return 1; }

#else
// Elsewhere (Linux / Android): no native audio path, 3D sound is unavailable.
YPM_EXPORT int32_t ypm_spatial_install(void) { return 0; }

YPM_EXPORT void ypm_spatial_process(void *const *chans, int planar, uint32_t ch,
                                    uint32_t frames, double rate) {
  (void)chans;
  (void)planar;
  (void)ch;
  (void)frames;
  (void)rate;
}

YPM_EXPORT void ypm_spatial_enable(int32_t on) { (void)on; }
YPM_EXPORT void ypm_spatial_reset(void) {}
#endif
