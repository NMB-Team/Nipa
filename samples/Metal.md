# Metal on macOS

Build Bael with `BAEL_BUILD_METAL=ON`. Compile Nipa applications with `-lib nipa -lib bael -D gfx_metal -D default_gfx_metal`; add `-D gfx_opengl` to retain OpenGL selection through `hxd.GraphicsDriverConfig`.

With Nipa and Bael registered in the current Haxe environment, run from the Nipa checkout:

```sh
haxe tests/metal-smoke.hxml
MTL_DEBUG_LAYER=1 minta tests/metal-smoke.hl
minta tests/metal-smoke.hl --gfx=opengl
```

Make the built Bael modules (`bael.hdll`, `metal.bael` and `opengl.bael`) and MintaVM native libraries available to the loader, for example through `DYLD_LIBRARY_PATH` on macOS. Run each graphics test with a 30-second timeout and in an isolated working directory. Tests exit with status zero after their pixel assertions pass.

The fixture checks buffer rewrites and batching, camera winding and depth, texture uploads and readbacks, offscreen state, texture reuse, color masks, mirrored sampling, stencil, compute buffers/textures, cube faces, mip levels and shrinking MRT attachment lists. Metal API Validation should report no errors.
