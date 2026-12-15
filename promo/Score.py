"""Saturday at Eight. Original piano and cello score in D, ca. 80 bpm.
Uses only the short instrumental recordings bundled in audio/ (see its README).
"""
from pathlib import Path
import os, subprocess, sys, wave
import numpy as np

R, BPM, N = 48000, 80, 48*48000
track = np.zeros((N,2))
rng = np.random.default_rng(1841)
piano, strings = {}, {}
for f in sorted(Path(__file__).with_name('audio').glob('*.flac')):
    sample = subprocess.check_output([os.getenv('FFMPEG','ffmpeg'),'-v','error','-i',str(f),
                                      '-ar',str(R),'-ac','2','-f','f32le','pipe:1'])
    x = np.frombuffer(sample,'<f4').reshape(-1,2).astype(float)
    key = f.stem.split('_')[1]
    is_piano = f.name.startswith('UR1')
    pitch = 12*(int(key[1])+(1 if is_piano else 2)) + dict(C=0,D=2,G=7,A=9)[key[0]]
    # Match the body of each instrument rather than the mechanical attack.
    x /= np.sqrt((x[R//9:R if is_piano else 3*R]**2).mean())
    (piano if is_piano else strings)[pitch] = x

def play(sec,note,gain,hold=2.55,bow=False):
    bank = strings if bow else piano
    root = min(bank,key=lambda k:abs(k-note))
    ratio = 2**((note-root)/12)
    sample = bank[root]
    start = int(R * sec)
    tail = 1.36 if bow else 0.79
    count = min(N-start, int((len(sample)-1)/ratio), int(R*(hold+tail)))
    t = np.arange(count)/R
    p = np.arange(count)*ratio
    signal = np.column_stack([np.interp(p,np.arange(len(sample)),ch) for ch in sample.T])
    attack = (1.02 if bow else 0.009)
    env = np.sin(np.clip(t/attack,0,1)*np.pi/2)**2
    env *= np.sin(np.clip((count/R-t)/tail,0,1)*np.pi/2)**2
    if bow: env *= 0.84-0.16*np.cos(t*1.7)
    else: env *= np.exp(-t*.32)
    track[start:start+count] += gain * signal * env[:,None]

# Left hand opens to a tenth. A short suspension, then a quieter answer.
# The right hand enters just behind each bass note. Commas in the melody
# are rests, leaving space for the final state of the on-screen operation.
bars = [
 ((38,45,54),[(.08,69),(.76,76),(1.52,74)]),
 ((42,49,57),[(.53,69),(1.27,66),(2.28,64)]),
 ((43,50,59),[(.04,66),(1.03,69),(1.50,71)]),
 ((45,52,59),[(.84,69),(2.17,64)]),
 ((47,54,62),[(.10,66),(.70,69),(1.48,76),(2.49,74)]),
 ((42,49,57),[(.73,73),(1.48,69),(2.24,66)]),
 ((43,50,57),[(.08,71),(1.14,69),(1.54,66),(2.29,62)]),
 ((45,52,61),[(1.46,64)]),
 ((40,47,54),[(.18,67),(.82,71),(1.68,76)]),
 ((43,50,59),[(.10,78),(.91,76),(1.48,74),(2.18,71)]),
 ((38,45,54),[(.21,69),(.83,74),(1.52,81),(2.20,78)]),
 ((45,52,61),[(.20,76),(1.44,73),(2.26,69)]),
 ((47,54,62),[(.18,71),(.76,74),(1.18,76),(1.59,78),(2.30,74)]),
 ((43,50,59),[(.08,76),(.91,71),(1.60,69),(2.41,66)]),
 ((45,52,59),[(.07,69),(.69,76),(1.48,73),(2.40,69)]),
 ((38,45,54),[(.16,62),(.27,69),(.43,74)])]
for i,(chord,melody) in enumerate(bars):
    t = .12 + 3*i
    dynamic = [1,.81,.91,.74,.87,.84,.77,.64,.79,.91,.96,.88,1.0,.93,.74,.75][i]
    for note,at,gain in zip(chord,[0,.38,.79] if i in (2,4,5,8,9,10,12,13) else [0,.047,.11],[.59,.31,.28]):
        play(t+at+rng.uniform(-.015,.012),note,gain*dynamic,2.39)
    for j,(at,note) in enumerate(melody):
        duration = 2.7 if i==15 else (1.4 if j==len(melody)-1 else 1.12)
        play(t+at+rng.uniform(-.025,.021),note,dynamic*(.56+.13*(j==0)+.08*(note>=73))*rng.uniform(.91,1.05),duration)
for k,n in enumerate([None,54,55,52,50,49,47,None,52,55,54,52,50,55,57,50]):
    if n: play(2.95*k+.22,n,.26 if k>=8 else .19,2.94,True)

# Short stereo room with diffuse early reflections. Trim hammer brightness
# a little. No notification, typing or cut sounds are mixed in.
def room(x):
    length=1<<22
    hz=np.fft.rfftfreq(length,1/R)
    z=np.arange(3*R)/R
    ir=rng.standard_normal(len(z))*np.exp(-z*2.6)*np.minimum(1,np.maximum(0,z-.024)*32)
    ir*=.52/np.linalg.norm(ir)
    for delay,g in [(.021,.09),(.038,.07),(.054,.08),(.078,.06)]:ir[int(R*delay)]+=g
    eq=(1-np.exp(-(hz/57)**4))/np.sqrt(1+(hz/3850)**3)
    wet=np.fft.rfft(ir,length)/np.sqrt(1+(hz/2050)**4)
    return np.fft.irfft(np.fft.rfft(x,length)*(1+wet)*eq,length)[:len(x)]
track = np.column_stack([room(channel) for channel in track.T])
track *= np.sin(np.clip(np.arange(N)[::-1]/R/2.24,0,1)*np.pi/2)[:,None]**2
track = np.tanh(track*.128 / np.sqrt(np.mean(track**2)))
track *= .79/max(.75,np.max(abs(track)))
with wave.open(sys.argv[1],"wb") as out:
    out.setparams((2,2,R,0,"NONE",""))
    out.writeframes((track*32766).astype('<i2').tobytes())
