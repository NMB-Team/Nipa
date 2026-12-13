package h3d.shader;

class Base2d extends hxsl.Shader {

	static var SRC = {

		@input var input : {
			var position : Vec2;
			var uv : Vec2;
			var color : Vec4;
			@perInstance var quadRect : Vec4;
			@perInstance var quadBasis : Vec3;
			@perInstance var quadUV : Vec4;
			@perInstance var quadColor : Vec4;
			@perInstance var quadTexture : Vec2;
			@perInstance var quadNativeTexture : Vec4;
		};

		var output : {
			var position : Vec4;
			var color : Vec4;
		};

		@global var time : Float;
		@param var zValue : Float;
		@param var texture : Sampler2D;
		@param var arrayTexture : Sampler2DArray;
		#if texture_filtering
		@param var runtimeMipMapFilter : Float;
		#end

		var spritePosition : Vec4;
		var absolutePosition : Vec4;
		var pixelColor : Vec4;
		var textureColor : Vec4;
		@var var calculatedUV : Vec2;

		@flat var textureHandle : IVec2;
		@const var indexedTexture : Bool;
		@const var nativeIndexedTexture : Bool;
		@const var arrayBatch : Bool;
		@const var instanced : Bool;
		@const var fullInstance : Bool;
		@const var isRelative : Bool;
		@param var color : Vec4;
		@param var absoluteMatrixA : Vec3;
		@param var absoluteMatrixB : Vec3;
		@param var filterMatrixA : Vec3;
		@param var filterMatrixB : Vec3;
		@const var hasUVPos : Bool;
		@param var uvPos : Vec4;

		@const var killAlpha : Bool;
		@const var pixelAlign : Bool;
		@param var halfPixelInverse : Vec2;
		@param var viewportA : Vec3;
		@param var viewportB : Vec3;

		var outputPosition : Vec4;

		function __init__() {
			if( instanced ) {
				var xy = input.position;
				var uvCorner = xy;
				var pos : Vec2;
				if( fullInstance ) {
					pos = input.quadRect.xy + xy * input.quadRect.zw + xy.yx * input.quadBasis.xy;
					if( input.quadBasis.z != 0. ) uvCorner = xy.yx;
				} else {
					pos = input.quadRect.xy + xy * vec2(abs(input.quadRect.z), input.quadRect.w);
					if( input.quadRect.z < 0. ) uvCorner = xy.yx;
				}
				spritePosition = vec4(pos, zValue, 1);
				calculatedUV = vec2(
					uvCorner.x == 0. ? input.quadUV.x : input.quadUV.z,
					uvCorner.y == 0. ? input.quadUV.y : input.quadUV.w
				);
				pixelColor = isRelative ? color * input.quadColor : input.quadColor;
			} else {
				spritePosition = vec4(input.position, zValue, 1);
				calculatedUV = hasUVPos ? input.uv * uvPos.zw + uvPos.xy : input.uv;
				pixelColor = isRelative ? color * input.color : input.color;
			}
			if( isRelative ) {
				absolutePosition.x = vec3(spritePosition.xy,1).dot(absoluteMatrixA);
				absolutePosition.y = vec3(spritePosition.xy,1).dot(absoluteMatrixB);
				absolutePosition.zw = spritePosition.zw;
			} else
				absolutePosition = spritePosition;
			if( indexedTexture ) {
				if( nativeIndexedTexture ) {
					var parts = ivec4(input.quadNativeTexture);
					textureHandle = ivec2(parts.x | (parts.y << 16), parts.z | (parts.w << 16));
				} else {
					textureHandle = ivec2(input.quadTexture);
				}

				var indexedSampler : Sampler2D;
				resolveSampler(textureHandle, indexedSampler);
				textureColor = indexedSampler.getGrad(calculatedUV, dFdx(calculatedUV), dFdy(calculatedUV));
			} else if( arrayBatch ) {
				textureHandle = ivec2(input.quadTexture);
				textureColor = arrayTexture.get(vec3(calculatedUV, float(textureHandle.x)));
			} else {
				textureColor = texture.get(calculatedUV);
			}
			#if texture_filtering
			if( !indexedTexture && !arrayBatch && runtimeMipMapFilter > 0.0 ) {
				var dx = dFdx(calculatedUV);
				var dy = dFdy(calculatedUV);
				var texSize = vec2(texture.size());
				var texDx = dx * texSize;
				var texDy = dy * texSize;
				var footprint = max(max(abs(texDx.x), abs(texDx.y)), max(abs(texDy.x), abs(texDy.y)));
				var amount = clamp(footprint - 1.0, 0.0, 1.0) * runtimeMipMapFilter;
				if( amount > 0.0 ) {
					var filtered = (
						texture.get(calculatedUV + 0.25 * dx + 0.25 * dy) +
						texture.get(calculatedUV + 0.25 * dx - 0.25 * dy) +
						texture.get(calculatedUV - 0.25 * dx + 0.25 * dy) +
						texture.get(calculatedUV - 0.25 * dx - 0.25 * dy)
					) * 0.25;
					textureColor = mix(textureColor, filtered, amount);
				}
			}
			#end
			pixelColor *= textureColor;
		}

		function vertex() {
			// transform from global to render texture coordinates
			var tmp = vec3(absolutePosition.xy, 1);
			tmp = vec3(tmp.dot(filterMatrixA), tmp.dot(filterMatrixB), 1);
			// transform to viewport
			outputPosition = vec4(
				tmp.dot(viewportA),
				tmp.dot(viewportB),
				absolutePosition.zw
			);
			// http://msdn.microsoft.com/en-us/library/windows/desktop/bb219690(v=vs.85).aspx
			if( pixelAlign ) outputPosition.xy -= halfPixelInverse;
			output.position = outputPosition;
		}

		function fragment() {
			if( killAlpha && pixelColor.a < 0.001 ) discard;
			output.color = pixelColor;
		}

	};


}
