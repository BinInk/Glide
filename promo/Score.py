"""Glide / East Bank. Original 20-bar instrumental and foley, 120 bpm."""
from array import array
import math, random, sys, wave
rate = 48000
size = 40 * rate
track = [array('f', [0]) * size for _ in range(2)]
rng = random.Random(145)
tau = math.tau
def note(t,midi,vel,decay,pan=0.5,bell=False):
    first = int(t*rate)
    hz = 440 * 2**((midi-69)/12)
    gains = [math.sqrt(1-pan)*vel,math.sqrt(pan)*vel]
    for j in range(min(size-first,int(rate*decay*5))):
        age=j/rate
        p = age * tau * hz
        env = min(1,age/(.009 if bell else .042)) * math.exp(-age/decay)
        wavelet = math.sin(p + .16*math.sin(2.001*p)*math.exp(-age*5))
        wavelet += .19*math.sin(p*2.003) + .12*math.sin(p*1.002)
        if bell: wavelet += .18*math.sin(p*3.996)*math.exp(-age*8)
        s = wavelet * env
        track[0][first+j]+=s*gains[0]
        track[1][first+j]+=s*gains[1]
def noise(t,duration,pan,volume,whoosh=False):
    first=int(t*rate)
    last=0
    for j in range(int(duration*rate)):
        rel=j/(rate*duration)
        last = last*.90 + .10*rng.uniform(-1,1)
        if whoosh:
            y=last*math.sin(math.pi*rel)**3
        else:
            y=(last*2 + .16*math.sin(j*.146 + math.sin(j*.032)))*math.exp(-rel*7)
        track[0][first+j]+=y*(1-pan)*volume
        track[1][first+j]+=y*pan*volume
# The two-note incoming message resolves when the completed ride is sent back.
changes = [(38,57,61,66), (45,56,59,64), (47,54,57,62), (43,54,59,62),
           (38,57,61,66), (42,57,61,64), (43,55,59,62), (45,55,59,64),
           (47,54,57,62), (43,54,59,62), (45,55,59,64), (38,57,61,66)]
melody = [[(.10,74),(.27,81)],[(.25,71),(1,69)],
          [(0,74),(.75,76),(1.25,78)],[(.5,71),(1.5,69)],
          [(0,78),(.5,81),(1.25,76)],[(.5,73),(1.25,69)],
          [(.5,71),(1.25,69)],[(.79,81),(.97,74)],
          [(0,74),(.5,78),(1.5,81)],[(.25,71),(1,69)],
          [(.25,76),(.75,73),(1.5,69)],[(0,74),(.25,81)]]
changes=changes[:8]+changes[2:6]+changes[4:8]+changes[8:]
melody=melody[:8]+[[],[(1,74)],[(.25,71),(1.25,69)],[(.75,78)]]+melody[4:8]+melody[8:]
for i,chord in enumerate(changes):
    a=2*i
    note(a,chord[0],.166,.81)
    for n in range(3):
        note(a+.062*n,chord[n+1],.055,.79,.25+n*.23)
    for offset,pitch in melody[i]:
        note(a+offset,pitch,.118 if i in (0,7,19) else .082,.39,rng.uniform(.36,.64),True)
    if 1<=i<19 and i not in (8,9,10):
        note(a+1,chord[0]+12,.072,.23)
        noise(a+.5,.093,.50,.09)
        noise(a+1.5,.075,.45,.10)
for t in [1.98,5.21,7.48,9.5,12.46,14.96,16.99,22.22,28.21,29.45,32.7,36.69]:
    noise(t,.39,.51,.118,True)
for t in [2.32,2.39,3.40,3.70,5.06,5.62,6.32,9.86,9.94,10.0,11.89,14.02,
          17.72,19.18,20.10,23.21,25.29,26.0,26.79,28.60,29.50,29.95,31.13,31.87,32.36,33.11]:
    noise(t,.052,.52,.55)
    noise(t+.063,.036,.46,.24)
for t in [.46,.58,.68,.84,.96,1.13,1.27,1.40,1.55,1.65]:
    noise(9.75+t,.045,.58,.36)
mix=array('h')
for j in range(size):
    env=min(1,j/(rate*.03),(size-j)/(rate*.70))
    for c in [0,1]:
        m=track[c][j]
        for k,wt in [(13320,.15),(21480,.09),(27000,.05)]:
            if j>k:m+=wt*track[1-c][j-k]
        mix.append(int(32764*env*math.tanh(m*1.46)))
with wave.open(sys.argv[1],"wb") as out:
    out.setparams((2,2,rate,0,"NONE",""))
    out.writeframes(mix.tobytes())
