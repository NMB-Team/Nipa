package hxd.fmt;

import format.png.Data;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import haxe.io.BytesInput;
import haxe.zip.InflateImpl;
import hxd.Pixels;

#if !hl
final class IndexedPng {
	public static function decode(data:Data):Pixels {
		final header = format.png.Tools.getHeader(data);
		final bits = header.colbits;
		if (header.color != ColIndexed || (bits != 1 && bits != 2 && bits != 4 && bits != 8))
			throw "Invalid indexed PNG format";
		if (header.width <= 0 || header.height <= 0 || header.width > Std.int(0x1FFFFFFF / header.height))
			throw "Invalid indexed PNG dimensions";

		var palette:Bytes = null;
		var alpha:Bytes = null;
		final compressed = new BytesBuffer();
		for (chunk in data) {
			switch (chunk) {
				case CPalette(bytes): palette = bytes;
				case CUnknown("tRNS", bytes): alpha = bytes;
				case CData(bytes): compressed.add(bytes);
				default:
			}
		}

		if (palette == null || palette.length == 0 || palette.length % 3 != 0 || palette.length > (1 << bits) * 3)
			throw "Invalid PNG palette";
		final entries = Std.int(palette.length / 3);
		if (alpha != null && alpha.length > entries)
			throw "Invalid PNG palette transparency";

		final colors = new Array<Int>();
		for (i in 0...entries) {
			final p = i * 3;
			final a = alpha != null && i < alpha.length ? alpha.get(i) : 255;
			colors.push(palette.get(p + 2) | (palette.get(p + 1) << 8) | (palette.get(p) << 16) | (a << 24));
		}

		final inflate = new InflateImpl(new BytesInput(compressed.getBytes()));
		final pixels = Pixels.alloc(header.width, header.height, BGRA);
		if (header.interlaced) {
			decodePass(inflate, pixels, colors, bits, 0, 0, 8, 8);
			decodePass(inflate, pixels, colors, bits, 4, 0, 8, 8);
			decodePass(inflate, pixels, colors, bits, 0, 4, 4, 8);
			decodePass(inflate, pixels, colors, bits, 2, 0, 4, 4);
			decodePass(inflate, pixels, colors, bits, 0, 2, 2, 4);
			decodePass(inflate, pixels, colors, bits, 1, 0, 2, 2);
			decodePass(inflate, pixels, colors, bits, 0, 1, 1, 2);
		} else {
			decodePass(inflate, pixels, colors, bits, 0, 0, 1, 1);
		}
		if (inflate.readBytes(Bytes.alloc(1), 0, 1) != 0)
			throw "Unexpected indexed PNG image data";

		return pixels;
	}

	static function decodePass(inflate:InflateImpl, pixels:Pixels, colors:Array<Int>, bits:Int, x0:Int, y0:Int, dx:Int, dy:Int) {
		if (x0 >= pixels.width || y0 >= pixels.height)
			return;

		final width = Std.int((pixels.width - x0 + dx - 1) / dx);
		final perByte = Std.int(8 / bits);
		final rowLength = Std.int((width + perByte - 1) / perByte) + 1;
		final mask = (1 << bits) - 1;
		var row = Bytes.alloc(rowLength);
		var previous = Bytes.alloc(rowLength);
		var y = y0;

		while (y < pixels.height) {
			if (inflate.readBytes(row, 0, rowLength) != rowLength)
				throw "Truncated indexed PNG image data";
			final filter = row.get(0);
			if (filter > 4)
				throw "Invalid PNG filter " + filter;

			// filters operate on packed bytes, not individual palette indices
			if (filter != 0) {
				for (i in 1...rowLength) {
					final left = i == 1 ? 0 : row.get(i - 1);
					final up = previous.get(i);
					final upperLeft = i == 1 ? 0 : previous.get(i - 1);
					final prediction = switch (filter) {
						case 1: left;
						case 2: up;
						case 3: (left + up) >> 1;
						case 4: paeth(left, up, upperLeft);
						default: 0;
					};
					row.set(i, (row.get(i) + prediction) & 255);
				}
			}

			var offset = (y * pixels.width + x0) * 4;
			for (x in 0...width) {
				final bit = x * bits;
				final index = (row.get(1 + (bit >>> 3)) >> (8 - bits - (bit & 7))) & mask;
				if (index >= colors.length)
					throw "Invalid PNG palette index";
				pixels.bytes.setInt32(offset, colors[index]);
				offset += dx * 4;
			}

			final temp = previous;
			previous = row;
			row = temp;
			y += dy;
		}
	}

	static inline function paeth(left:Int, up:Int, upperLeft:Int):Int {
		final prediction = left + up - upperLeft;
		final dl = Math.abs(prediction - left);
		final du = Math.abs(prediction - up);
		final dul = Math.abs(prediction - upperLeft);
		return dl <= du && dl <= dul ? left : du <= dul ? up : upperLeft;
	}
}
#end
