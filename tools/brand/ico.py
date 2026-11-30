"""Packs the rendered 16, 32 and 48 pixel icons into docs/favicon.ico, for browsers and tools that ask for /favicon.ico."""
import pathlib
from PIL import Image
here = pathlib.Path(__file__).resolve().parent
big = Image.open(here / "favicon-48.png").convert("RGBA")
big.save(here.parent.parent / "docs" / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)],
         append_images=[Image.open(here / f"favicon-{n}.png").convert("RGBA") for n in (16, 32)])
for n in (16, 32, 48): (here / f"favicon-{n}.png").unlink()
print("wrote docs/favicon.ico")
