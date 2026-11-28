"""Draws the IPA Finder app icon (green box + magnifier) -> AppIcon-1024.png."""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "IPAFinder", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
S = 2048
top, bot = (40, 220, 150), (10, 140, 88)
grad = Image.linear_gradient("L").resize((S, S))
img = Image.composite(Image.new("RGB", (S, S), bot), Image.new("RGB", (S, S), top), grad).convert("RGBA")
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * .05, 0, S * .85, S * .6], fill=(255, 255, 255, 60))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(200)))

# box (package)
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
box = [S * .2, S * .3, S * .68, S * .78]
ImageDraw.Draw(shadow).rounded_rectangle([box[0], box[1] + S * .03, box[2], box[3] + S * .03], int(S * .06), fill=(0, 60, 30, 110))
img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(50)))
d = ImageDraw.Draw(img)
d.rounded_rectangle(box, int(S * .06), fill=(255, 255, 255, 255))
d.rectangle([box[0], S * .42, box[2], S * .45], fill=(21, 196, 126, 255))
d.rectangle([S * .4, box[1], S * .48, S * .45], fill=(21, 196, 126, 255))
# "IPA" bars
for i, w in enumerate([.3, .22]):
    y = S * (.55 + i * .08)
    d.rounded_rectangle([S * .27, y, S * (.27 + w), y + S * .04], int(S * .02), fill=(200, 236, 220, 255))

# magnifier
cx, cy, r = S * .66, S * .62, S * .15
d.ellipse([cx - r - S * .035, cy - r - S * .035, cx + r + S * .035, cy + r + S * .035], fill=(14, 60, 40, 255))
d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(235, 255, 245, 255))
d.line([(cx + r * .75, cy + r * .75), (S * .86, S * .86)], fill=(14, 60, 40, 255), width=int(S * .07))
img = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT, "PNG")
print("wrote", OUT)
