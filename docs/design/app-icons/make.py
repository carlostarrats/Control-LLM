import math, random, sys
from PIL import Image, ImageDraw, ImageFilter, ImageChops, ImageFont
SRC = sys.argv[1]
FONT = sys.argv[2]
S = 1024
logo = Image.open(SRC).convert("RGBA")
alpha = logo.split()[3]
def mask(scale=0.62, dx=0, dy=0):
    w = int(S*scale); m = alpha.resize((w, int(w*alpha.height/alpha.width)), Image.LANCZOS)
    out = Image.new("L", (S,S), 0); out.paste(m, ((S-m.width)//2+dx, (S-m.height)//2+dy)); return out
M = mask()
def solid(c): return Image.new("RGB", (S,S), c)
def put(bg, color, m=M): 
    bg = bg.copy(); bg.paste(Image.new("RGB",(S,S),color), (0,0), m); return bg
def hexc(h): h=h.lstrip('#'); return tuple(int(h[i:i+2],16) for i in (0,2,4))
RED, INK, WHITE, NAVY, ORANGE = hexc("#FF6B6B"), hexc("#141414"), hexc("#F2F2F2"), hexc("#0E1A3D"), hexc("#FF7A2E")
def lines(m, pitch=22, th=11, horiz=True):
    l = Image.new("L",(S,S),0); d=ImageDraw.Draw(l)
    for i in range(0,S,pitch):
        if horiz: d.rectangle([0,i,S,i+th], fill=255)
        else: d.rectangle([i,0,i+th,S], fill=255)
    return ImageChops.multiply(m, l)

def bars_img():
    img = solid(hexc("#05060F")); d = ImageDraw.Draw(img); pitch=30; w=18
    stops=[hexc("#3FE0A0"),hexc("#2FA8FF"),hexc("#2340FF"),hexc("#7A2BFF")]
    lm = Image.new("L",(S,S),0); dl=ImageDraw.Draw(lm)
    col = Image.new("RGB",(S,S)); dc=ImageDraw.Draw(col)
    for x in range(0,S,pitch):
        t=x/S; k=min(int(t*3),2); u=t*3-k; a,b=stops[k],stops[k+1]
        c=tuple(int(a[i]+(b[i]-a[i])*u) for i in range(3))
        dc.rectangle([x,0,x+w,S], fill=c); dl.rectangle([x,0,x+w,S], fill=255)
    m = ImageChops.multiply(M, lm); img.paste(col,(0,0),m); return img

def bars_bg(ring, halo=True):
    # Meter turned inside out: the gradient bars fill the whole icon and the ring is solid on top
    img = solid(hexc("#05060F")); pitch=30; w=18
    stops=[hexc("#3FE0A0"),hexc("#2FA8FF"),hexc("#2340FF"),hexc("#7A2BFF")]
    col = Image.new("RGB",(S,S)); dc=ImageDraw.Draw(col); lm = Image.new("L",(S,S),0); dl=ImageDraw.Draw(lm)
    for x in range(0,S,pitch):
        t=x/S; k=min(int(t*3),2); u=t*3-k; a,b=stops[k],stops[k+1]
        dc.rectangle([x,0,x+w,S], fill=tuple(int(a[i]+(b[i]-a[i])*u) for i in range(3))); dl.rectangle([x,0,x+w,S], fill=255)
    img.paste(col,(0,0),lm)
    if halo: img = put(img, hexc("#05060F"), M.filter(ImageFilter.MaxFilter(25)))
    return put(img, ring)

def smear_img(bg=RED):
    img = solid(bg); trail = Image.new("L",(S,S),0)
    for k in range(1,60):
        sh = ImageChops.offset(M, 0, k*5); trail = ImageChops.lighter(trail, sh.point(lambda v, k=k: int(v*(1-k/60)**1.6)))
    trail = trail.filter(ImageFilter.GaussianBlur(6))
    img.paste(Image.new("RGB",(S,S),INK),(0,0),trail.point(lambda v:int(v*0.55)))
    return put(img, INK)

def hatch(m, pitch=26, th=8):
    l = Image.new("L",(S*2,S*2),0); d=ImageDraw.Draw(l)
    for i in range(-S*2, S*2, pitch):
        d.line([(i,0),(i+S*2,S*2)], fill=255, width=th); d.line([(i+S*2,0),(i,S*2)], fill=255, width=th)
    l = l.crop((S//2,S//2,S//2+S,S//2+S)); return ImageChops.multiply(m, l)

icons = {}
AMBERP = hexc("#FFB020")
icons["01-classic"] = put(solid(RED), INK)
icons["02-night"] = put(solid((0,0,0)), WHITE)
icons["03-paper"] = put(solid(WHITE), INK)
icons["04-navy"] = put(solid(NAVY), WHITE)
icons["05-amber"] = put(solid(ORANGE), INK)
def pixel_img():
    n=41; small=M.resize((n,n), Image.BOX); img=solid(INK); d=ImageDraw.Draw(img); c=S/n; rnd=random.Random(4)
    for y in range(n):
        for x in range(n):
            v=small.getpixel((x,y))
            if v>100 or (v>20 and rnd.random()<0.5): d.rectangle([x*c,y*c,(x+1)*c,(y+1)*c], fill=RED)
    return img
icons["06-pixel"] = pixel_img()
icons["07-scanline"] = put(solid((12,8,2)), AMBERP, lines(M))
icons["08-meter"] = bars_img()
icons["09-smear"] = smear_img()
img = solid(INK); img = put(img, hexc("#3A1C1C"), M.filter(ImageFilter.MaxFilter(9)))
icons["10-crosshatch"] = put(img, RED, hatch(M))
# 11 glitch: the ring cut into horizontal bands shifted sideways, black with red and blue edges, on white
def glitch_img(bg=WHITE, left="#1F6BFF", right="#FF2D3D"):
    img = solid(bg); rnd = random.Random(9); y = 0
    shifted = Image.new("L", (S,S), 0)
    while y < S:
        h = rnd.choice([18, 26, 40, 64, 90]); dx = rnd.choice([0,0,0,-46,32,70,-90,18])
        band = M.crop((0, y, S, min(S, y+h))); shifted.paste(band, (dx, y)); y += h
    img = put(img, hexc(left), ImageChops.offset(shifted, -14, 0))
    img.paste(Image.new("RGB",(S,S),hexc(right)), (0,0), ImageChops.offset(shifted, 14, 0))
    return put(img, INK, shifted)
icons["11-glitch"] = glitch_img()
# halftone: the ring printed as round dots that shrink toward its edges, ink on white
def halftone_img():
    img = solid(WHITE); d = ImageDraw.Draw(img); p = 22
    soft = M.filter(ImageFilter.GaussianBlur(14))
    for y in range(p//2, S, p):
        for x in range(p//2 + (y//p % 2) * p//2, S, p):
            v = soft.getpixel((x, y)) / 255
            r = p * 0.62 * math.sqrt(v)
            if r > 1.2: d.ellipse([x-r, y-r, x+r, y+r], fill=INK)
    return img
icons["12-halftone"] = halftone_img()
icons["13-smear-white"] = smear_img(WHITE)
# option to compare: Glitch on the app red, orange instead of red on the split so it is not red on red
icons["11-glitch-red"] = glitch_img(RED, "#1F6BFF", "#FFA52E")
# Order shown in Settings: mixed so no two neighbors share a background
ORDER = ["01-classic","02-night","03-paper", "06-pixel","12-halftone","09-smear",
         "11-glitch-red","07-scanline","05-amber", "08-meter","13-smear-white","10-crosshatch"]
icons = {f"{i+1:02d}-{k[3:]}": icons[k] for i,k in enumerate(ORDER)}
for k,v in icons.items(): v.save(f"{k}.png")
# contact sheet, 3 per row, rounded
cols=3; t=300; pad=40; rows=math.ceil(len(icons)/cols)
sheet=Image.new("RGB",(cols*(t+pad)+pad, rows*(t+pad+30)+pad),(28,28,28)); d=ImageDraw.Draw(sheet)
rm=Image.new("L",(t,t),0); ImageDraw.Draw(rm).rounded_rectangle([0,0,t-1,t-1], radius=int(t*0.225), fill=255)
for i,(k,v) in enumerate(icons.items()):
    x=pad+(i%cols)*(t+pad); y=pad+(i//cols)*(t+pad+30)
    sheet.paste(v.resize((t,t),Image.LANCZOS),(x,y),rm); d.text((x,y+t+8), k, fill=(200,200,200))
sheet.save("sheet.png"); print(len(icons))
