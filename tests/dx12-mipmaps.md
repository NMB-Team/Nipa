# DirectX 12 mipmap diagnostic

Build and run from the Nipa checkout with Minta and Bael on the runtime path.

```powershell
haxe tests/dx12-mipmaps.hxml
hl tests/dx12-mipmaps.hl --debug --bindless
haxe tests/dx12-mipmaps.hxml -D gfx_d3d12ma -D gfx_d3d12_transient_aliasing -D dx12_gpu_validation
hl tests/dx12-mipmaps.hl --debug --bindless
```

Mipmapped textures regenerate after an upload to the most detailed resident mip.
Arrays and cubemaps update the uploaded layer, and a volume update waits for the
complete base level. Explicitly uploaded mips survive automatic regeneration
and act as sources for later levels. Use `ManualMipMapGen` for fully supplied
chains. A render target can regenerate via `h3d.pass.MipMaps.generate` once the
base is initialized.

The driver writes directly to a typed UAV where available. Render targets and
formats without typed UAV stores use per-mip RTVs. The raster path handles sRGB through sRGB views, so filtering
happens in linear light and alpha stays linear. The area kernel uses the full
source footprint even for odd dimensions. Devices may expose distinct format
capabilities. Formats must provide shader loads and either typed UAV stores or
RTV writes for the resource dimension. Block-compressed, depth/stencil, and
integer formats have no automatic color mip path. An ordinary sample-only
texture allocated with `ManualMipMapGen` has no GPU write view for explicit
generation. Add `Target` or `Writable` when creating a manually triggered
GPU-generated chain.

The generator uses the existing direct-queue barriers and copy-queue waits.
Its frame-owned descriptors keep application descriptor tables stable during
restoration. A destination mip produced via an RTV is cleared on first use to
initialize placed-resource metadata. Generation introduces no temporary
textures or CPU-GPU waits. Each mip uses one dispatch per contiguous array
range, or one draw per RTV slice. A profiled optimization could combine several
mips per dispatch.
