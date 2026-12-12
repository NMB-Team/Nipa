package h3d.mat;

@:allow(h3d.impl.driver.Driver)
class TextureHandle {
	public var texture(default, null) : h3d.mat.Texture;
	public var handle(default, null) : haxe.Int64;
	@:allow(h3d.impl.driver.dx12.DX12Driver)
	var startingMip : Int;
	@:allow(h3d.impl.driver.dx12.DX12Driver)
	var slice : Int;

	function new(t : h3d.mat.Texture, handle : haxe.Int64) {
		texture = t;
		startingMip = t.startingMip;
		slice = t.slice;
		this.handle = handle;
	}
}
