# The bodies of the devices

Laptop, tablet and phone are drawn once by Blender and committed as finished pictures: by day, by night, and their shadow. Building the site needs no Blender.

- `bake.py` models the three bodies from `geometry.json` and renders them. It writes the pictures and `layout.json`, which says where each body and its screen lie.
- `encode.mjs` gives the night its light and writes the `.webp` files.
- To draw them again: `blender -b -P bake.py -- raw 32 256`, then `node encode.mjs raw`. Both take some minutes and need about 60 MB beside this folder; `raw/` is not committed.

The screens are no pictures. They are HTML from `src/drawing/devices.mjs`.
