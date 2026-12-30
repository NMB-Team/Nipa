# Nipa

[![Build status](https://github.com/NMB-Team/Nipa/actions/workflows/main.yml/badge.svg)](https://github.com/NMB-Team/Nipa/actions/workflows/main.yml)

Nipa is a game engine for Haxe. Start with sprites, text, and a camera, then bring in 3D without leaving the same app. When you need a shadow pass of your own or want to see why a scene is doing too much work, you can get down to the render targets, shaders, and draw calls.

The engine gives you a different place to start depending on what you're building:

- **2D:** Use `h2d` for sprites, tile groups, text, and UI. Sprite batches can use multiple textures, and Nipa can skip groups that are outside the visible area.
- **3D:** Use `h3d` for meshes, materials, lights, and shadows. Start with the PBR renderer, or write your own passes. Nipa can cull and draw batches on the GPU on backends with the required features.
- **Shaders:** Write shaders in HXSL alongside your Haxe code. Set parameters from the game and use shaders for materials, post-processing, or compute work.

Browser builds use JavaScript with WebGL or WebGPU. Native builds pair [MintaVM](https://github.com/NMB-Team/MintaVM) with [Bael](https://github.com/NMB-Team/Bael) for windowing and graphics. Both targets use Bael's audio API; the browser uses WebAudio and needs only Bael's Haxe sources, not MintaVM or native binaries.

## Run your first sample

Install [Haxe](https://haxe.org/download/) and make sure `haxe` and `haxelib` are on your path. From a Nipa checkout:

```sh
haxelib dev nipa .
haxelib git format https://github.com/HaxeFoundation/format --skip-dependencies
haxelib git bael https://github.com/NMB-Team/Bael --skip-dependencies
haxelib git hscript https://github.com/HaxeFoundation/hscript --skip-dependencies
cd samples
haxe gen.hxml
cd build/base2D
haxe base2D_js.hxml
```

Open `index.html` in a WebGL-capable browser. To use WebGPU instead, compile with `haxe base2D_js.hxml -D gfx_webgpu` and serve the page from localhost or HTTPS in a WebGPU-capable browser. WebGPU is available only on the JavaScript target. If your browser blocks local files, serve that directory over HTTP. [Base2D.hx](samples/Base2D.hx) puts the Haxe logo and some text on screen. [Base3D.hx](samples/Base3D.hx) is the next stop if you want to work with a 3D scene, and [Pbr.hx](samples/Pbr.hx) shows the PBR renderer.

## Run on a native backend

Set up MintaVM so that `minta` is on your path. Register Bael with `haxelib dev bael /path/to/Bael` and make its native modules available to MintaVM. Use Bael bindings and native binaries from the same revision. Include `audio.bael` if your application uses native sound.

Inside a generated sample directory, compile the HXML for the backend you want and run the resulting `.hl` file:

| Backend | Base2D build file | Output |
| --- | --- | --- |
| OpenGL | `base2D_hl.hxml` | `base2D.hl` |
| Vulkan | `base2D_hlvulkan.hxml` | `base2D_vulkan.hl` |
| Direct3D 11 (Windows) | `base2D_hldx11.hxml` | `base2D_dx11.hl` |
| Direct3D 12 (Windows) | `base2D_hldx12.hxml` | `base2D_dx12.hl` |

For example, run `haxe base2D_hl.hxml` followed by `minta base2D.hl`. Not every sample targets every backend. For Metal, see the [macOS build notes](samples/Metal.md).

For your own native project, use `-lib nipa` and `-lib bael`. Select the backends to compile with `gfx_opengl`, `gfx_vulkan`, `gfx_dx11`, `gfx_dx12`, or `gfx_metal`. When several are compiled in, use a matching `default_gfx_*` define to set the default, or select a compiled backend through `hxd.GraphicsDriverConfig`. Without backend defines, the native path defaults to OpenGL.

## Take control of a frame

Start with the built-in renderer. If you need a chain of passes of your own, [`h3d.RenderGraph`](h3d/RenderGraph.hx) is optional. Define the passes and the resources they read or write, then execute the graph from the render callback. Import persistent textures and buffers rather than making the graph own them. Use transient targets for scratch work inside the graph, and release the graph when you're done with it.

If you're trying to make a scene cheaper, start by measuring it. The [multi-texture 2D benchmark](samples/MultiTexture2DBenchmark.hx) reports draw calls and frame timings for different sprite and texture workloads. The [DX12 transfer benchmark](samples/Dx12TransferBenchmark.md) focuses on uploads and readbacks.

## Build notes

- The [CI workflow](.github/workflows/main.yml) lists the dependencies and commands for compiling the engine and the full sample set.
- Set `hxd.System.BACKGROUND_WINDOW` before creating a window if it should open without taking focus. For automated runs, `AI_AGENT` suppresses native exception dialogs.
- With `-D nipa_mt_hxsl_cache`, tune shader and pipeline preload concurrency through `hxsl.CacheFile2.LINK_THREADS` and `PSO_THREADS`. Set `PSO_THREADS` to `0` to create pipelines on the shader workers.
- The JavaScript `-D dx12` target is for the Origin DX12 host. It needs that host's `dx.*` and `hl.*` bindings and does not run in a regular browser.

## License

See [LICENSE.md](LICENSE.md) for the license and notices.
