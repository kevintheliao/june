"""Generates June's original start/stop sounds (sounds/start.wav, sounds/stop.wav).
Warm detuned-sine chord that swells in with a small pitch rise, airy noise whoosh, long soft reverb."""
import numpy as np, soundfile as sf
R = 48000
rng = np.random.default_rng(7)

def lowpass(x, fc):
    X = np.fft.rfft(x); f = np.fft.rfftfreq(len(x), 1 / R)
    return np.fft.irfft(X / (1 + (f / fc) ** 4), len(x))

def bandsweep(x, f0, f1):  # noise shaped by a moving band, done in short overlapping frames
    out, n, hop = np.zeros_like(x), 2048, 512
    win = np.hanning(n)
    for i in range(0, len(x) - n, hop):
        fc = f0 * (f1 / f0) ** (i / len(x))
        X = np.fft.rfft(x[i:i + n] * win); f = np.fft.rfftfreq(n, 1 / R)
        out[i:i + n] += np.fft.irfft(X * np.exp(-((np.log(f + 1) - np.log(fc)) ** 2) / 0.15), n)
    return out

def reverb(x, secs=1.4, mix=0.35):
    t = np.arange(int(R * secs)) / R
    ir = rng.standard_normal(len(t)) * np.exp(-t * 4.5)
    ir = lowpass(ir, 5000)
    wet = np.fft.irfft(np.fft.rfft(x, len(x) + len(ir)) * np.fft.rfft(ir, len(x) + len(ir)))[: len(x)]
    wet /= np.abs(wet).max() + 1e-9
    return (1 - mix) * x / (np.abs(x).max() + 1e-9) + mix * wet

def sound(chord, rise, total=1.3, whoosh=(900, 4500)):
    t = np.arange(int(R * total)) / R
    bend = 2 ** ((rise / 12) * (1 - np.exp(-t / 0.07)))          # smooth glide by `rise` semitones
    pad = np.zeros_like(t)
    for k, f in enumerate(chord):
        for det in (-4, 4):                                       # detuned pair = lush chorus
            ph = 2 * np.pi * np.cumsum(f * bend * 2 ** (det / 1200)) / R
            pad += (0.9 ** k) * (np.sin(ph) + 0.12 * np.sin(2 * ph))
    swell = (1 - np.exp(-t / 0.08)) * np.exp(-t * 3.0)             # soft attack, long smooth decay
    pad *= swell
    air = bandsweep(rng.standard_normal(len(t)), *whoosh) * np.exp(-((t - 0.09) / 0.07) ** 2)
    x = pad / np.abs(pad).max() + 0.06 * air / (np.abs(air).max() + 1e-9)
    x = reverb(lowpass(x, 3200), mix=0.4)
    x[-int(R * 0.3):] *= np.linspace(1, 0, int(R * 0.3))
    return (x / np.abs(x).max() * 0.28).astype(np.float32)

# D major 9 voicing (D5 F#5 A5 E6), rising into it; release falls back down
# D major 9 voicing an octave lower (D4 F#4 A4 E5): calm, warm; gentle 1-semitone glide
sf.write("sounds/start.wav", sound([293.7, 370.0, 440.0, 659.3], rise=+1, whoosh=(500, 2500)), R)
sf.write("sounds/stop.wav", sound([293.7, 370.0, 440.0, 659.3], rise=-1, total=1.0, whoosh=(2500, 500)), R)
