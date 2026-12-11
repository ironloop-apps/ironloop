import math, sys
from PIL import Image, ImageDraw, ImageFilter
S=4096
# diagonal gradient background
top=(32,36,92); bot=(122,58,226)
g=Image.new("RGB",(S,S))
px=g.load()
small=Image.new("L",(256,256)); small.putdata([min(255,(x+y)//2) for y in range(256) for x in range(256)])
grad=small.resize((S,S),Image.BICUBIC)
g=Image.composite(Image.new("RGB",(S,S),bot),Image.new("RGB",(S,S),top),grad)
# soft glow behind ring
glow=Image.new("L",(S,S),0); d=ImageDraw.Draw(glow)
d.ellipse([S*0.22,S*0.22,S*0.78,S*0.78],fill=110)
glow=glow.filter(ImageFilter.GaussianBlur(S*0.08))
g=Image.composite(Image.new("RGB",(S,S),(255,120,200)),g,glow)
# open ring
ring=Image.new("L",(S,S),0); d=ImageDraw.Draw(ring)
c=S/2; r=S*0.27; w=int(S*0.11)
start,end=-52,232  # degrees, gap at upper right
d.arc([c-r,c-r,c+r,c+r],start=start+0,end=end+0,fill=255,width=w)
# rounded caps
for a in (start,end):
    x=c+(r-w/2)*math.cos(math.radians(a)); y=c+(r-w/2)*math.sin(math.radians(a))
    d.ellipse([x-w/2,y-w/2,x+w/2,y+w/2],fill=255)
# dot in gap
a=math.radians(-90); rr=r-w/2
x=c+rr*math.cos(a); y=c+rr*math.sin(a); dr=w*0.36
d.ellipse([x-dr,y-dr,x+dr,y+dr],fill=255)
g.paste((255,255,255),mask=ring)
g.resize((1024,1024),Image.LANCZOS).save(sys.argv[1])
