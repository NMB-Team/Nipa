package hxd.snd.bael;

#if (hl && bael && !usesys)
import bael.audio.Miniaudio;
import hxd.snd.Data;

/** Decode only the requested PCM frames through Bael, including streaming seeks. */
class NativeData extends Data {
	final decoder:StreamDecoder;

	public function new(bytes:haxe.io.Bytes) {
		decoder = StreamDecoder.open(bytes);

		if (decoder == null)
			throw "Failed to decode audio: " + Miniaudio.describeLastError();

		channels = decoder.channels;
		samples = decoder.samples;
		samplingRate = decoder.sampleRate;
		sampleFormat = F32;

		if (channels <= 0 || samplingRate <= 0 || samples <= 0) {
			decoder.dispose();

			throw "Invalid or empty audio";
		}
	}

	override function decodeBuffer(out:haxe.io.Bytes, outPos:Int, sampleStart:Int, sampleCount:Int):Void {
		if (sampleCount == 0)
			return;

		// the native decoder needs a four-byte aligned offset
		final bpp = getBytesPerSample();
		final aligned = (outPos & 3) == 0;
		final target = aligned ? out : haxe.io.Bytes.alloc(sampleCount * bpp);
		final pos = aligned ? outPos : 0;

		final decoded = decoder.decode(target, pos, sampleStart, sampleCount);

		if (decoded != sampleCount)
			throw "Incomplete audio decode at sample " + sampleStart;

		if (!aligned) out.blit(outPos, target, 0, sampleCount * bpp);
	}
}
#end
