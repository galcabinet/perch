import sys
from PIL import Image, ImageDraw, ImageFilter
N=1024; K=4; W=N*K
def squircle(size, box, n=5.0):
    # superellipse mask, the macOS icon shape
    m=Image.new("L",(size,size),0); px=m.load()
    x0,y0,x1,y1=box; cx=(x0+x1)/2; cy=(y0+y1)/2; a=(x1-x0)/2; b=(y1-y0)/2
    for y in range(int(y0),int(y1)):
        dy=abs((y+0.5-cy)/b)**n
        if dy>1: continue
        w=a*(1-dy)**(1/n)
        ImageDraw.Draw(m).line([(cx-w,y),(cx+w,y)],fill=255)
    return m
pad=100*K
mask=squircle(W,(pad,pad,W-pad,W-pad))
# background: deep graphite, a little lighter at the top
bg=Image.new("RGB",(W,W))
d=ImageDraw.Draw(bg)
top=(52,55,62); bot=(22,23,27)
for y in range(W):
    t=min(max((y-pad)/(W-2*pad),0),1)
    d.line([(0,y),(W,y)],fill=tuple(int(top[i]+(bot[i]-top[i])*t) for i in range(3)))
icon=Image.new("RGBA",(W,W),(0,0,0,0))
# soft shadow under the tile
sh=Image.new("RGBA",(W,W),(0,0,0,0))
sh.paste((0,0,0,110),(0,12*K),mask)
sh=sh.filter(ImageFilter.GaussianBlur(14*K))
icon=Image.alpha_composite(icon,sh)
icon.paste(bg,(0,0),mask)
d=ImageDraw.Draw(icon)
# the perch: one calm line, and three dots sitting on it
cx=W/2; y=W*0.585
x0=W*0.235; x1=W*0.765; lw=30*K
d.rounded_rectangle([x0,y-lw/2,x1,y+lw/2],radius=lw/2,fill=(236,236,240,255))
r=70*K; gap=172*K
for i,c in enumerate([(52,199,120),(245,190,50),(238,96,90)]):
    x=cx+(i-1)*gap; cy=y-lw/2-r-12*K
    d.ellipse([x-r,cy-r,x+r,cy+r],fill=c+(255,))
# a thin light edge at the top of the tile
edge=Image.new("RGBA",(W,W),(0,0,0,0))
ImageDraw.Draw(edge).rectangle([0,0,W,W],fill=(255,255,255,26))
inner=squircle(W,(pad+3*K,pad+5*K,W-pad-3*K,W-pad+2*K))
from PIL import ImageChops
ring=ImageChops.subtract(mask,inner)
hl=Image.new('RGBA',(W,W),(0,0,0,0)); hl.paste((255,255,255,38),(0,0),ring); icon=Image.alpha_composite(icon,hl)
icon=icon.resize((N,N),Image.LANCZOS)
icon.save(sys.argv[1])
