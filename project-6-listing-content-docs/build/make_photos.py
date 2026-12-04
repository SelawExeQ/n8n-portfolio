import sys, os
from PIL import Image, ImageDraw, ImageFont
OUT=sys.argv[1]
def font(sz):
    for p in ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf","/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf"]:
        if os.path.exists(p): return ImageFont.truetype(p, sz)
    return ImageFont.load_default()
def base(label, sub):
    W,H=1200,800; im=Image.new("RGB",(W,H)); d=ImageDraw.Draw(im)
    for y in range(H):
        t=y/H; d.line([(0,y),(W,y)], fill=(int(11+10*t),int(29+60*t),int(58+50*t)))
    return im,d,W,H
def save(im,d,W,H,label,name):
    d.rectangle([0,H-90,W,H], fill=(8,20,40))
    d.text((40,H-72), label, font=font(34), fill=(94,234,212))
    d.text((W-560,H-62), "Placeholder photo - fictional listing", font=font(24), fill=(180,190,200))
    im.save(os.path.join(OUT,name))
# condo tower
im,d,W,H=base("","")
for i,(x,h) in enumerate([(380,520),(560,600),(740,460)]):
    d.rectangle([x,H-90-h,x+150,H-90], fill=(30,64,105), outline=(94,234,212), width=3)
    for r in range(H-90-h+20, H-110, 40):
        for c in range(x+15, x+140, 35): d.rectangle([c,r,c+20,r+22], fill=(250,204,21) if (r+c)%3==0 else (60,100,140))
save(im,d,W,H,"LUNHAW REALTY  |  CONDO","condo.png")
# house
im,d,W,H=base("","")
d.rectangle([380,380,820,710], fill=(30,64,105), outline=(94,234,212), width=4)
d.polygon([(340,390),(600,200),(860,390)], fill=(20,184,166))
d.rectangle([560,560,640,710], fill=(15,35,60)); d.rectangle([430,450,520,530], fill=(250,204,21)); d.rectangle([680,450,770,530], fill=(250,204,21))
d.rectangle([0,710,W,H-90], fill=(22,101,52))
save(im,d,W,H,"LUNHAW REALTY  |  HOUSE & LOT","house_lot.png")
# lot
im,d,W,H=base("","")
d.polygon([(150,700),(450,420),(1050,420),(1100,700)], fill=(22,101,52), outline=(94,234,212))
for x in range(200,1100,120): d.line([(x,700),(x+60,430)], fill=(94,234,212), width=2)
d.ellipse([950,120,1060,230], fill=(250,204,21))
save(im,d,W,H,"LUNHAW REALTY  |  LOT","lot.png")
# rental
im,d,W,H=base("","")
d.rectangle([300,300,900,700], fill=(30,64,105), outline=(94,234,212), width=4)
d.rectangle([360,360,560,520], fill=(250,204,21)); d.rectangle([640,360,840,700], fill=(15,35,60))
d.text((380,560), "FOR RENT", font=font(48), fill=(94,234,212))
save(im,d,W,H,"LUNHAW REALTY  |  FOR RENT","rental.png")
print(os.listdir(OUT))
