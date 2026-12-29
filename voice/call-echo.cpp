// awl's "take my echo out of calls": a LADSPA plugin that PipeWire's filter-chain runs (voice/call-echo.py).
//
// On a call, the other person's speakers can play your voice into their microphone, and you hear
// yourself a moment later. What arrives is far from what you said: it has been compressed for the call
// twice, coloured by their room and speakers, and it comes 0.1 to 1.4 seconds late, by an amount that
// changes. An ordinary echo canceller subtracts the wave itself, which no longer matches. This one goes by
// loudness: how much of your voice there was in each part of the pitch range, moment by moment.
//
//  1. Both sounds are cut into 21 ms pieces (overlapping by half) and into bands.
//  2. The delay: at which one do the ups and downs of your voice show up in the call? Nothing is
//     touched until they clearly do, so a call without an echo (or music) goes through as it came.
//  3. How loud your voice comes back in each band, learnt from the quieter side of what's seen: the
//     other person talking only ever adds to it.
//  4. Each band is turned down by as much of it as that echo is. Where they talk over you, what is
//     louder than the echo stays.
//
// Ports: In L, In R (the call), Mic (what you say), Out L, Out R, Strength (0 is off, 1 normal).
#include <algorithm>
#include <cmath>
#include <complex>
#include <cstring>
#include <vector>

namespace {
constexpr int N = 1024, HOP = 512, BINS = N / 2 + 1, BANDS = 36;
constexpr float PI = 3.14159265358979f;

struct Fft {
	std::complex<float> w[N / 2];
	int rev[N];
	Fft() {
		for (int i = 0; i < N / 2; i++) w[i] = std::polar(1.f, -2 * PI * i / N);
		for (int i = 0, j = 0; i < N; i++) { rev[i] = j; int b = N >> 1; for (; b && (j & b); b >>= 1) j ^= b; j |= b; }
	}
	void run(std::complex<float> *x, bool back) const {
		for (int i = 0; i < N; i++) if (i < rev[i]) std::swap(x[i], x[rev[i]]);
		for (int len = 2; len <= N; len <<= 1)
			for (int i = 0, step = N / len; i < N; i += len)
				for (int k = 0; k < len / 2; k++) {
					const std::complex<float> t = back ? std::conj(w[k * step]) : w[k * step];
					const std::complex<float> a = x[i + k], b = x[i + k + len / 2] * t;
					x[i + k] = a + b;
					x[i + k + len / 2] = a - b;
				}
	}
};

struct CallEcho {
	float fs;
	Fft fft;
	float win[N];
	int edge[BANDS + 1];
	float centre[BANDS];
	int maxLag, minLag, hist;       // in pieces
	float *port[6] {};
	float inL[N] {}, inR[N] {}, mic[N] {}, outL[N] {}, outR[N] {};
	int fill = 0;                   // samples of the next piece so far
	// loudness of your voice, piece by piece (a ring), and its ups and downs
	std::vector<float> pow_, ups;
	int now = 0;
	long pieces = 0;
	float slowMic[BANDS], slowCall[BANDS], floorMic[BANDS], floorCall[BANDS];
	std::vector<float> cross;       // per delay
	float eMic = 0, eCall = 0;
	std::vector<float> eUps;        // energy of the ups and downs, per piece
	int lag = -1, candidate = -1, held = 0;
	float sure = 0;                 // 0..1: is there an echo at all
	float back[BANDS];              // how loud your voice comes back (dB against what you said)
	float tail[BANDS] {};
	float gain[BANDS], gainAll = 1;
	float sxy = 0, sxx = 0, syy = 0; // the last half second at that delay: only your echo, or them too?
	float only = 0;                 // 0..1: nothing but echo
	int taught = 0;                 // pieces learnt from

	explicit CallEcho(float rate) : fs(rate) {
		for (int i = 0; i < N; i++) win[i] = std::sqrt(0.5f - 0.5f * std::cos(2 * PI * i / N));
		const float lo = 90, hi = std::min(16000.f, fs * 0.45f);
		auto mel = [](float f) { return std::log1p(f / 500.f); };
		for (int b = 0; b <= BANDS; b++) {
			const float f = 500.f * std::expm1(mel(lo) + (mel(hi) - mel(lo)) * b / BANDS);
			edge[b] = std::max(b ? edge[b - 1] + 1 : 1, int(std::lround(f * N / fs)));
		}
		edge[BANDS] = std::min(edge[BANDS], BINS);
		for (int b = 0; b < BANDS; b++) centre[b] = 0.5f * (edge[b] + edge[b + 1] - 1);
		const float per = fs / HOP;
		minLag = int(0.12f * per); // sooner isn't a call: it's someone singing along
		maxLag = int(1.4f * per);
		hist = maxLag + 64;
		pow_.assign(size_t(hist) * BANDS, 0);
		ups.assign(size_t(hist) * BANDS, 0);
		eUps.assign(hist, 0);
		cross.assign(maxLag + 1, 0);
		reset();
	}
	void reset() {
		std::fill(pow_.begin(), pow_.end(), 0.f);
		std::fill(ups.begin(), ups.end(), 0.f);
		std::fill(eUps.begin(), eUps.end(), 0.f);
		std::fill(cross.begin(), cross.end(), 0.f);
		for (int b = 0; b < BANDS; b++) { slowMic[b] = slowCall[b] = -90; floorMic[b] = floorCall[b] = -90; back[b] = -20; gain[b] = 1; tail[b] = 0; }
		std::memset(inL, 0, sizeof inL); std::memset(inR, 0, sizeof inR); std::memset(mic, 0, sizeof mic);
		std::memset(outL, 0, sizeof outL); std::memset(outR, 0, sizeof outR);
		fill = 0; now = 0; pieces = 0; lag = candidate = -1; held = 0; sure = 0; eMic = eCall = 0; gainAll = 1; sxy = sxx = syy = only = 0; taught = 0;
	}
	static float db(float p) { return 10 * std::log10(p + 1e-11f); }

	void piece(float strength) {
		static thread_local std::complex<float> a[N], c[N];
		// two real signals in one transform: left and right; then the mic
		for (int i = 0; i < N; i++) { a[i] = { inL[i] * win[i], inR[i] * win[i] }; c[i] = { mic[i] * win[i], 0 }; }
		fft.run(a, false);
		fft.run(c, false);
		float P[BANDS], M[BANDS];
		for (int b = 0; b < BANDS; b++) {
			float p = 0, m = 0;
			for (int k = edge[b]; k < edge[b + 1]; k++) { p += std::norm(a[k]) + std::norm(a[(N - k) % N]); m += std::norm(c[k]); }
			const float s = 1.f / (float(N) * float(edge[b + 1] - edge[b]));
			P[b] = p * s * 0.25f; // both sides together, as one
			M[b] = m * s;
		}
		now = (now + 1) % hist;
		pieces++;
		float *pw = &pow_[size_t(now) * BANDS], *up = &ups[size_t(now) * BANDS], callUp[BANDS];
		float em = 0, ec = 0;
		for (int b = 0; b < BANDS; b++) {
			pw[b] = M[b];
			const float m = db(M[b]), p = db(P[b]);
			auto follow = [](float &f, float v) { f += v < f ? 0.2f * (v - f) : std::min(0.02f, v - f); }; // the quiet between words
			follow(floorMic[b], m);
			follow(floorCall[b], p);
			const float m1 = std::max(m, floorMic[b] + 6), p1 = std::max(p, floorCall[b] + 4);
			slowMic[b] += 0.02f * (m1 - slowMic[b]);
			slowCall[b] += 0.02f * (p1 - slowCall[b]);
			up[b] = std::clamp(m1 - slowMic[b], -15.f, 15.f);
			callUp[b] = std::clamp(p1 - slowCall[b], -15.f, 15.f);
			em += up[b] * up[b];
			ec += callUp[b] * callUp[b];
		}
		eUps[now] = em;
		// ---- the delay
		const float keep = 0.9965f; // about 3 seconds
		eMic = eMic * keep + em;
		eCall = eCall * keep + ec;
		int best = -1;
		float top = 0, sum = 0;
		for (int d = minLag; d <= maxLag; d++) {
			const float *u = &ups[size_t((now - d + hist) % hist) * BANDS];
			float s = 0;
			for (int b = 0; b < BANDS; b++) s += u[b] * callUp[b];
			cross[d] = cross[d] * keep + s;
			sum += std::abs(cross[d]);
			if (cross[d] > top) { top = cross[d]; best = d; }
		}
		const float usual = sum / float(maxLag - minLag + 1);
		const float like = top / (std::sqrt(eMic * eCall) + 1e4f); // how alike, 0..1
		rho = like; peak = usual > 0 ? top / usual : 0;
		// Sure of it takes more the first time than once it's known
		const bool found = pieces > 60 && peak > 3.f && (like > 0.34f || (sure > 0.3f && like > 0.24f && std::abs(best - lag) < 12));
		if (found) {
			if (std::abs(best - candidate) <= 1) held++; else { candidate = best; held = 0; }
			if (held > 20 && best != lag) { if (lag < 0 || std::abs(best - lag) > 40) taught = 0; lag = best; }
		} else held = 0;
		const bool same = found && lag >= 0 && std::abs(best - lag) <= 2;
		// Sure while it keeps matching; it wears off slowly (your silence, or theirs over you, isn't the
		// echo ending), quicker when you talk and it plainly doesn't come back
		if (same) sure = std::min(1.f, sure + 0.04f);
		else if (like < 0.12f && eMic > 3e5f) sure = std::max(0.f, sure - 0.004f);
		// ---- only your echo just now, or them talking too?
		if (lag >= 0) {
			const float *u = &ups[size_t((now - lag + hist) % hist) * BANDS];
			float xy = 0, xx = 0;
			for (int b = 0; b < BANDS; b++) { xy += u[b] * callUp[b]; xx += u[b] * u[b]; }
			sxy = sxy * 0.975f + xy; sxx = sxx * 0.975f + xx; syy = syy * 0.975f + ec;
			const float near = sxy / (std::sqrt(sxx * syy) + 2e3f);
			only += 0.15f * (std::clamp((near - 0.3f) / 0.2f, 0.f, 1.f) - only);
		}
		// ---- the echo in each band, and how far to turn it down
		float want[BANDS], loudEcho = 0, loudCall = 0;
		if (lag >= 0) {
			const float drop = std::pow(10.f, -60.f / 10 * HOP / (fs * 0.45f)); // their room rings on a while
			// quick at first, then slowly, and not while they talk
			const float pace = taught < 200 ? 0.5f : only > 0.5f ? 0.15f : 0.f;
			bool learnt = false;
			for (int b = 0; b < BANDS; b++) {
				float s = 0;
				for (int j = -3; j <= 3; j++) s = std::max(s, pow_[size_t((now - lag + j + 2 * hist) % hist) * BANDS + b]); // it isn't quite steady
				tail[b] = std::max(s, tail[b] * drop);
				const float said = db(tail[b]), came = db(P[b]);
				if (pace > 0 && sure > 0.2f && said > std::max(floorMic[b] + 20, -80.f) && db(s) > said - 3) {
					back[b] += pace * (came - said > back[b] ? 0.38f : -0.62f); // rests at the louder side of the quieter ones
					back[b] = std::clamp(back[b], -60.f, 20.f);
					learnt = true;
				}
			}
			if (learnt) taught++;
			// alone, it goes with a good margin; under their voice it's mostly hidden, and theirs matters more
			const float margin = 1.5f + 6.5f * only, least = 0.2f + (0.01f - 0.2f) * only;
			for (int b = 0; b < BANDS; b++) { // bands that hardly had any of your voice go by their neighbours
				const float n = (back[std::max(0, b - 1)] + back[b] + back[std::min(BANDS - 1, b + 1)]) / 3;
				const float e = tail[b] * std::pow(10.f, (std::max(back[b], n) + margin) / 10);
				const float g2 = (P[b] - strength * e) / (P[b] + 1e-12f);
				want[b] = std::max(std::sqrt(std::max(g2, 0.f)), least);
				loudEcho += std::min(e, P[b]) * (edge[b + 1] - edge[b]);
				loudCall += P[b] * (edge[b + 1] - edge[b]);
			}
		} else for (int b = 0; b < BANDS; b++) want[b] = 1;
		// nearly all of it is echo: all of it goes, the crumbs left in odd bands too
		const float share = loudCall > 0 ? loudEcho / loudCall : 0;
		const float all = lag >= 0 && share > 0.85f && only > 0.4f ? 0.03f : 1.f;
		gainAll += (all < gainAll ? 0.5f : 0.35f) * (all - gainAll);
		for (int b = 0; b < BANDS; b++) {
			const float w = 1 - sure * std::min(1.f, strength) * (1 - want[b] * gainAll);
			gain[b] += (w < gain[b] ? 0.7f : 0.35f) * (w - gain[b]);
		}
		// ---- applied, smoothly from band to band
		int b = 0;
		for (int k = 0; k < BINS; k++) {
			while (b < BANDS - 1 && k > centre[b + 1]) b++;
			const float t = b < BANDS - 1 ? std::clamp((k - centre[b]) / (centre[b + 1] - centre[b]), 0.f, 1.f) : 0.f;
			const float g = gain[b] + (b < BANDS - 1 ? t * (gain[b + 1] - gain[b]) : 0.f);
			a[k] *= g;
			if (k && k < N / 2) a[N - k] *= g;
		}
		fft.run(a, true);
		std::memmove(outL, outL + HOP, HOP * sizeof(float));
		std::memmove(outR, outR + HOP, HOP * sizeof(float));
		std::memset(outL + HOP, 0, HOP * sizeof(float));
		std::memset(outR + HOP, 0, HOP * sizeof(float));
		for (int i = 0; i < N; i++) { outL[i] += a[i].real() * win[i] / N; outR[i] += a[i].imag() * win[i] / N; }
	}
	float rho = 0, peak = 0;

	void run(unsigned long n) {
		const float strength = port[5] ? std::clamp(*port[5], 0.f, 2.f) : 1.f;
		for (unsigned long i = 0; i < n; i++) {
			const float l = port[0][i], r = port[1][i], m = port[2] ? port[2][i] : 0.f;
			port[3][i] = outL[fill];
			port[4][i] = outR[fill];
			inL[HOP + fill] = std::isfinite(l) ? l : 0.f;
			inR[HOP + fill] = std::isfinite(r) ? r : 0.f;
			mic[HOP + fill] = std::isfinite(m) ? m : 0.f;
			if (++fill == HOP) {
				fill = 0;
				piece(strength);
				std::memmove(inL, inL + HOP, HOP * sizeof(float));
				std::memmove(inR, inR + HOP, HOP * sizeof(float));
				std::memmove(mic, mic + HOP, HOP * sizeof(float));
			}
		}
	}
};

// ---- LADSPA, as its header has it (not needed to build this)
struct Hint { int hints; float lower, upper; };
struct Descriptor {
	unsigned long id; const char *label; int properties; const char *name, *maker, *copyright;
	unsigned long ports; const int *kinds; const char *const *names; const Hint *hints; void *data;
	void *(*instantiate)(const Descriptor *, unsigned long);
	void (*connect)(void *, unsigned long, float *);
	void (*activate)(void *);
	void (*run)(void *, unsigned long);
	void (*runAdding)(void *, unsigned long);
	void (*setGain)(void *, float);
	void (*deactivate)(void *);
	void (*cleanup)(void *);
};
constexpr int INPUT = 1, OUTPUT = 2, CONTROL = 4, AUDIO = 8;
const int kinds[] = { INPUT | AUDIO, INPUT | AUDIO, INPUT | AUDIO, OUTPUT | AUDIO, OUTPUT | AUDIO, INPUT | CONTROL };
const char *const names[] = { "In L", "In R", "Mic", "Out L", "Out R", "Strength" };
const Hint hints[] = { {}, {}, {}, {}, {}, { 1 | 2 | 0x240, 0, 2 } }; // from 0 to 2, 1 unless told
const Descriptor plugin = {
	4180001, "awl_call_echo", 0, "awl: take my echo out of calls", "awl", "GPL-3.0-or-later", 6, kinds, names, hints, nullptr,
	[](const Descriptor *, unsigned long rate) -> void * { return new CallEcho(float(rate)); },
	[](void *h, unsigned long p, float *to) { if (p < 6) static_cast<CallEcho *>(h)->port[p] = to; },
	[](void *h) { static_cast<CallEcho *>(h)->reset(); },
	[](void *h, unsigned long n) { static_cast<CallEcho *>(h)->run(n); },
	nullptr, nullptr, nullptr,
	[](void *h) { delete static_cast<CallEcho *>(h); }
};
} // namespace

extern "C" __attribute__((visibility("default"))) const Descriptor *ladspa_descriptor(unsigned long i) { return i == 0 ? &plugin : nullptr; }
#ifdef AWL_TEST
extern "C" __attribute__((visibility("default"))) void awl_state(void *h, float *o) { auto *c = static_cast<CallEcho *>(h); o[0] = c->lag * HOP / c->fs * 1000; o[1] = c->rho; o[2] = c->peak; o[3] = c->sure; o[4] = c->back[8]; o[5] = c->only; }
#endif
