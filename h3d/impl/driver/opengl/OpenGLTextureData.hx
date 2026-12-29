package h3d.impl.driver.opengl;

#if (bael && !js)
#if hl
typedef IndexedTextureView = {
	var view : bael.opengl.resource.Textures.Texture;
	var handle : h3d.mat.TextureHandle;
}
#end

typedef OpenGLTextureData = {
	var t : bael.opengl.resource.Textures.Texture;
	var width : Int;
	var height : Int;
	var internalFmt : Int;
	@:optional var channelFmt : Null<Int>;
	var pixelFmt : Int;
	var bits : Int;
	var bind : Int;
	@:optional var uploadSizes : Map<Int, { width : Int, height : Int }>;
	#if hl
	@:optional var indexedViews : Map<Int, IndexedTextureView>;
	@:optional var immutable2D : Bool;
	#end
	#if multidriver
	var driver : h3d.impl.driver.Driver;
	#end
}
#end
