import sys,re
from collections import deque
previous=deque(maxlen=15)
function=''
targets=0
for line in sys.stdin:
    m=re.match(r'^[a-f0-9]+ <(.+)>:',line)
    if m:
        function=m[1]
        previous.clear()
    if 'drawGlyphBox' not in function or 'call' not in line or 'memset' not in line:
        previous.append(line.rstrip());continue
    print(function, *previous,line.rstrip(),'',sep='\n');targets+=1
    previous.append(line.rstrip())
if not targets:
    sys.exit('No memset calls found in the sampled glyph function')
