package hxd.fmt;

import format.png.Data;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import haxe.io.BytesInput;
import haxe.zip.InflateImpl;
import hxd.Pixels;

#if !hl
final class Png {
	public static function decode(data:Data, ?requestedFormat:PixelFormat):Pixels {
		final header = format.png.Tools.getHeader(data);
		final bits = header.colbits;
		final channels = switch (header.color) {
			case ColIndexed:
				if (bits != 1 && bits != 2 && bits != 4 && bits != 8)
					throw "Invalid indexed PNG format";
				1;
			case ColGrey(false):
				if (bits != 1 && bits != 2 && bits != 4 && bits != 8 && bits != 16)
					throw "Invalid grayscale PNG format";
				1;
			case ColGrey(true):
				if (bits != 8 && bits != 16)
					throw "Invalid grayscale PNG format";
				2;
			case ColTrue(false):
				if (bits != 8 && bits != 16)
					throw "Invalid RGB PNG format";
				3;
			case ColTrue(true):
				if (bits != 8 && bits != 16)
					throw "Invalid RGBA PNG format";
				4;
		};
		final format:PixelFormat = switch (requestedFormat) {
			case RGBA, BGRA, ARGB, R16U, RG16U, RGB16U, RGBA16U: requestedFormat;
			default:
				if (bits != 16) BGRA else switch (header.color) {
					case ColGrey(false): R16U;
					case ColGrey(true): RG16U;
					case ColTrue(_): RGBA16U;
					default: throw "Invalid PNG format";
				}
		};
		final pixelSize = Pixels.calcStride(1, format);
		if (header.width <= 0 || header.height <= 0 || header.width > Std.int(0x7FFFFFFF / (header.height * 1.0 * pixelSize))
			|| header.width * 1.0 * channels * bits / 8 > 0x7FFFFFFE)
			throw "Invalid PNG dimensions";

		var palette:Bytes = null;
		var transparency:Bytes = null;
		final compressed = new BytesBuffer();
		for (chunk in data) {
			switch (chunk) {
				case CPalette(bytes): palette = bytes;
				case CUnknown("tRNS", bytes): transparency = bytes;
				case CData(bytes): compressed.add(bytes);
				default:
			}
		}

		final colors = new Array<Int>();
		var transparentRed = -1;
		var transparentGreen = -1;
		var transparentBlue = -1;
		switch (header.color) {
			case ColIndexed:
				if (palette == null || palette.length == 0 || palette.length % 3 != 0 || palette.length > (1 << bits) * 3)
					throw "Invalid PNG palette";
				final entries = Std.int(palette.length / 3);
				if (transparency != null && (transparency.length == 0 || transparency.length > entries))
					throw "Invalid PNG palette transparency";
				for (i in 0...entries) {
					final p = i * 3;
					final a = transparency != null && i < transparency.length ? transparency.get(i) : 255;
					colors.push(palette.get(p) | (palette.get(p + 1) << 8) | (palette.get(p + 2) << 16) | (a << 24));
				}
			case ColGrey(false):
				if (transparency != null) {
					if (transparency.length != 2)
						throw "Invalid grayscale PNG transparency";
					transparentRed = readUInt16(transparency, 0);
				}
			case ColTrue(false):
				if (transparency != null) {
					if (transparency.length != 6)
						throw "Invalid RGB PNG transparency";
					transparentRed = readUInt16(transparency, 0);
					transparentGreen = readUInt16(transparency, 2);
					transparentBlue = readUInt16(transparency, 4);
				}
			case ColGrey(true), ColTrue(true):
				if (transparency != null)
					throw "Invalid PNG transparency chunk";
		}

		final inflate = new InflateImpl(new BytesInput(compressed.getBytes()));
		final pixels = Pixels.alloc(header.width, header.height, format);
		final decoder = new Png(header, pixels, channels, pixelSize, colors, transparentRed, transparentGreen, transparentBlue);

		if (header.interlaced) {
			decoder.decodePass(inflate, 0, 0, 8, 8);
			decoder.decodePass(inflate, 4, 0, 8, 8);
			decoder.decodePass(inflate, 0, 4, 4, 8);
			decoder.decodePass(inflate, 2, 0, 4, 4);
			decoder.decodePass(inflate, 0, 2, 2, 4);
			decoder.decodePass(inflate, 1, 0, 2, 2);
			decoder.decodePass(inflate, 0, 1, 1, 2);
		} else {
			decoder.decodePass(inflate, 0, 0, 1, 1);
		}
		if (inflate.readBytes(Bytes.alloc(1), 0, 1) != 0)
			throw "Unexpected PNG image data";

		return pixels;
	}

	final header:Header;
	final pixels:Pixels;
	final channels:Int;
	final pixelSize:Int;
	final colors:Array<Int>;
	final transparentRed:Int;
	final transparentGreen:Int;
	final transparentBlue:Int;

	function new(header:Header, pixels:Pixels, channels:Int, pixelSize:Int, colors:Array<Int>, transparentRed:Int, transparentGreen:Int, transparentBlue:Int) {
		this.header = header;
		this.pixels = pixels;
		this.channels = channels;
		this.pixelSize = pixelSize;
		this.colors = colors;
		this.transparentRed = transparentRed;
		this.transparentGreen = transparentGreen;
		this.transparentBlue = transparentBlue;
	}

	function decodePass(inflate:InflateImpl, x0:Int, y0:Int, dx:Int, dy:Int) {
		if (x0 >= pixels.width || y0 >= pixels.height)
			return;

		final width = Std.int((pixels.width - x0 + dx - 1) / dx);
		final bits = header.colbits;
		final filterBpp = Math.ceil(bits * channels / 8);
		final rowLength = Math.ceil(width * 1.0 * bits * channels / 8) + 1;
		final sampleMax = (1 << bits) - 1;
		final sourceMax = header.color == ColIndexed ? 255 : sampleMax;
		final outputMax = switch (pixels.format) {
			case R16U, RG16U, RGB16U, RGBA16U: 65535;
			default: 255;
		};
		var row = Bytes.alloc(rowLength);
		var previous = Bytes.alloc(rowLength);
		var y = y0;

		while (y < pixels.height) {
			if (inflate.readBytes(row, 0, rowLength) != rowLength)
				throw "Truncated PNG image data";
			final filter = row.get(0);
			// filters operate on packed bytes, using the full source pixel stride
			switch (filter) {
				case 0:
				case 1:
					for (i in (1 + filterBpp)...rowLength)
						row.set(i, (row.get(i) + row.get(i - filterBpp)) & 255);
				case 2:
					for (i in 1...rowLength)
						row.set(i, (row.get(i) + previous.get(i)) & 255);
				case 3:
					for (i in 1...rowLength) {
						final left = i <= filterBpp ? 0 : row.get(i - filterBpp);
						row.set(i, (row.get(i) + ((left + previous.get(i)) >> 1)) & 255);
					}
				case 4:
					for (i in 1...rowLength) {
						final left = i <= filterBpp ? 0 : row.get(i - filterBpp);
						final upperLeft = i <= filterBpp ? 0 : previous.get(i - filterBpp);
						row.set(i, (row.get(i) + paeth(left, previous.get(i), upperLeft)) & 255);
					}
				default:
					throw "Invalid PNG filter " + filter;
			}

			final offset = (y * pixels.width + x0) * pixelSize;
			if (bits == 8 && header.color.match(ColTrue(true)) && outputMax == 255) {
				switch (pixels.format) {
					case RGBA:
						if (dx == 1)
							pixels.bytes.blit(offset, row, 1, width * 4);
						else
							for (x in 0...width)
								pixels.bytes.setInt32(offset + x * dx * 4, row.getInt32(1 + x * 4));
					case BGRA:
						for (x in 0...width)
							pixels.bytes.setInt32(offset + x * dx * 4, Pixels.switchBR(row.getInt32(1 + x * 4)));
					case ARGB:
						for (x in 0...width) {
							final rgba = row.getInt32(1 + x * 4);
							pixels.bytes.setInt32(offset + x * dx * 4, (rgba >>> 24) | (rgba << 8));
						}
					default:
						throw "Invalid PNG output format";
				}
			} else {
				decodePixels(row, offset, width, dx, sampleMax, sourceMax, outputMax);
			}

			final temp = previous;
			previous = row;
			row = temp;
			y += dy;
		}
	}

	function decodePixels(row:Bytes, offset:Int, width:Int, dx:Int, sampleMax:Int, sourceMax:Int, outputMax:Int) {
		final bits = header.colbits;
		for (x in 0...width) {
			final sample = x * channels;
			var r:Int, g:Int, b:Int, a:Int;
			switch (header.color) {
				case ColIndexed:
					final index = getSample(row, sample, bits, sampleMax);
					if (index >= colors.length)
						throw "Invalid PNG palette index";
					final c = colors[index];
					r = c & 255;
					g = (c >>> 8) & 255;
					b = (c >>> 16) & 255;
					a = c >>> 24;
				case ColGrey(hasAlpha):
					r = g = b = getSample(row, sample, bits, sampleMax);
					a = hasAlpha ? getSample(row, sample + 1, bits, sampleMax) : r == transparentRed ? 0 : sourceMax;
				case ColTrue(hasAlpha):
					r = getSample(row, sample, bits, sampleMax);
					g = getSample(row, sample + 1, bits, sampleMax);
					b = getSample(row, sample + 2, bits, sampleMax);
					a = hasAlpha ? getSample(row, sample + 3, bits, sampleMax) :
						r == transparentRed && g == transparentGreen && b == transparentBlue ? 0 : sourceMax;
			}

			if (sourceMax != outputMax) {
				r = scale(r, sourceMax, outputMax);
				g = scale(g, sourceMax, outputMax);
				b = scale(b, sourceMax, outputMax);
				a = scale(a, sourceMax, outputMax);
			}
			switch (pixels.format) {
				case BGRA: pixels.bytes.setInt32(offset, b | (g << 8) | (r << 16) | (a << 24));
				case RGBA: pixels.bytes.setInt32(offset, r | (g << 8) | (b << 16) | (a << 24));
				case ARGB: pixels.bytes.setInt32(offset, a | (r << 8) | (g << 16) | (b << 24));
				case R16U: pixels.bytes.setUInt16(offset, r);
				case RG16U:
					pixels.bytes.setUInt16(offset, r);
					pixels.bytes.setUInt16(offset + 2, a);
				case RGB16U, RGBA16U:
					pixels.bytes.setUInt16(offset, r);
					pixels.bytes.setUInt16(offset + 2, g);
					pixels.bytes.setUInt16(offset + 4, b);
					if (pixels.format == RGBA16U)
						pixels.bytes.setUInt16(offset + 6, a);
				default: throw "Invalid PNG output format";
			}
			offset += dx * pixelSize;
		}
	}

	static inline function getSample(row:Bytes, sample:Int, bits:Int, mask:Int):Int {
		if (bits == 16)
			return readUInt16(row, 1 + sample * 2);
		if (bits == 8)
			return row.get(1 + sample);
		final bit = sample * bits;
		return (row.get(1 + (bit >>> 3)) >> (8 - bits - (bit & 7))) & mask;
	}

	static inline function readUInt16(bytes:Bytes, pos:Int):Int {
		return (bytes.get(pos) << 8) | bytes.get(pos + 1);
	}

	static inline function scale(value:Int, sourceMax:Int, targetMax:Int):Int {
		return sourceMax == 65535 && targetMax == 255 ? value >>> 8 : Std.int(value * 1.0 * targetMax / sourceMax);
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
