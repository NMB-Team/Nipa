package hxd.snd.bael;

#if (bael && (hl || js) && !usesys)
import hxd.snd.Driver;
import hxd.snd.Data.SampleFormat;
import hxd.snd.effect.Pitch;
import hxd.snd.effect.LowPass;
import hxd.snd.effect.Spatialization;
import hxd.snd.effect.Reverb;
import hxd.snd.effect.Delay;
import hxd.snd.effect.Equalizer;
import hxd.snd.effect.HighPass;
import bael.audio.QueueDriver;

/** Nipa's channel/resource policy over Bael's platform audio API. */
class Driver implements hxd.snd.Driver {
	final audio:QueueDriver;

	public function new() {
		audio = new QueueDriver();
	}

	public inline function getSampleRate() return audio.getSampleRate();

	public inline function hasHrtf():Bool return audio.hasHrtf();

	public function hasFeature(d:DriverFeature):Bool return d == MasterVolume;

	public function setMasterVolume(value:Float):Void audio.setMasterVolume(value);

	public function setListenerParams(position:h3d.Vector, direction:h3d.Vector, up:h3d.Vector, ?velocity:h3d.Vector):Void {
		audio.setListenerParams(-position.x, position.y, position.z, -direction.x, direction.y, direction.z,
			-up.x, up.y, up.z, velocity == null ? 0. : -velocity.x, velocity == null ? 0. : velocity.y, velocity == null ? 0. : velocity.z);
	}

	public function createSource():SourceHandle return audio.createSource();

	public function playSource(source:SourceHandle):Void audio.playSource(source);

	public function stopSource(source:SourceHandle):Void audio.stopSource(source);

	public function setSourceVolume(source:SourceHandle, value:Float):Void audio.setSourceVolume(source, value);

	public function destroySource(source:SourceHandle):Void audio.destroySource(source);

	public function createBuffer():BufferHandle return audio.createBuffer();

	public function setBufferData(buffer:BufferHandle, data:haxe.io.Bytes, size:Int, format:SampleFormat, channelCount:Int, samplingRate:Int):Void {
		final pcm:bael.audio.SampleFormat = switch format {
			case UI8: UI8;
			case I16: I16;
			case F32: F32;
		};

		audio.setBufferData(buffer, data, size, pcm, channelCount, samplingRate);
	}

	public function destroyBuffer(buffer:BufferHandle):Void audio.destroyBuffer(buffer);

	public function queueBuffer(source:SourceHandle, buffer:BufferHandle, sampleStart:Int, endOfStream:Bool):Void audio.queueBuffer(source, buffer, sampleStart, endOfStream);

	public function unqueueBuffer(source:SourceHandle, buffer:BufferHandle):Void audio.unqueueBuffer(source, buffer);

	public function getProcessedBuffers(source:SourceHandle):Int return audio.getProcessedBuffers(source);

	public function getPlayedSampleCount(source:SourceHandle):Int return audio.getPlayedSampleCount(source);

	public function update():Void audio.update();

	public function dispose():Void audio.dispose();

	public function getEffectDriver(type:String):EffectDriver<Dynamic> {
		return switch type {
			case "pitch": new PitchEffect(audio);
			case "spatialization": new SpatialEffect(audio);
			case "lowpass" if (audio.hasLowPass()): new LowPassEffect(audio);
			case "reverb": new ReverbEffect(audio);
			case "delay": new DelayEffect(audio);
			case "equalizer": new EqualizerEffect(audio);
			case "highpass": new HighPassEffect(audio);
			default: new EffectDriver<Dynamic>();
		};
	}
}

private class PitchEffect extends EffectDriver<Pitch> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:Pitch, source:SourceHandle):Void {
		audio.setSourcePitch(source, Math.min(32., Math.max(.001, e.value)));
	}

	override function unbind(e:Pitch, source:SourceHandle):Void audio.setSourcePitch(source, 1.);
}

private class SpatialEffect extends EffectDriver<Spatialization> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:Spatialization, source:SourceHandle):Void {
		audio.setSourceHrtf(source, e.hrtf);
		audio.setSourceSpatialization(source, true, -e.position.x, e.position.y, e.position.z,
			-e.direction.x, e.direction.y, e.direction.z, e.rollOffFactor, e.referenceDistance,
			e.maxDistance == null ? 3.40282347e38 : e.maxDistance, -e.velocity.x, e.velocity.y, e.velocity.z);
	}

	override function unbind(e:Spatialization, source:SourceHandle):Void {
		audio.setSourceHrtf(source, false);
		audio.setSourceSpatialization(source, false, 0., 0., 0., 0., 0., -1., 1., 1., 100.);
	}

	override function tailDuration(e:Spatialization):Float {
		#if js
		// allow a short tail because Web Audio hides the panner impulse length
		return e.hrtf && audio.hasHrtf() ? .05 : 0.;
		#else
		// the native queue already includes the HRTF tail
		return 0.;
		#end
	}
}

private class LowPassEffect extends EffectDriver<LowPass> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:LowPass, source:SourceHandle):Void audio.setSourceLowPass(source, true, e.gainHF);

	override function unbind(e:LowPass, source:SourceHandle):Void audio.setSourceLowPass(source, false, 1.);
}

/** Legacy I3DL controls are mapped to the shared algorithmic reverb parameters.
	The original presets stay source-compatible, not acoustically identical. */
private class ReverbEffect extends EffectDriver<Reverb> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	static inline function clamp(v:Float, lo:Float, hi:Float):Float return Math.max(lo, Math.min(hi, v));

	static inline function mbGain(v:Float):Float return Math.pow(10., v / 2000.);

	static function wet(e:Reverb):Float {
		final reflectionGain = mbGain(e.reflections);
		final lateGain = mbGain(e.reverb);

		return clamp(e.wetDryMix * .01 * mbGain(e.room) * (reflectionGain + lateGain) * .5, 0., 1.);
	}

	static function preDelay(e:Reverb):Float return clamp(e.reflectionsDelay + e.reverbDelay, 0., .3);

	override function apply(e:Reverb, source:SourceHandle):Void {
		final w = wet(e);
		final damping = 1. - Math.sqrt(clamp(mbGain(e.roomHF) * e.decayHFRatio, 0., 1.));
		final size = clamp((e.density + e.diffusion) * .005, 0., 1.);

		audio.setSourceReverb(source, w > 0., w, clamp(e.decayTime, .1, 20.), damping, preDelay(e), size);
	}

	override function unbind(e:Reverb, source:SourceHandle):Void {
		audio.setSourceReverb(source, false, 0., 1., .5, 0., .5);
	}

	override function tailDuration(e:Reverb):Float return wet(e) > 0. ? clamp(e.decayTime, .1, 20.) + preDelay(e) : 0.;
}

private class DelayEffect extends EffectDriver<Delay> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:Delay, source:SourceHandle):Void {
		audio.setSourceDelay(source, e.wet > 0., Math.max(.001, Math.min(2., e.seconds)),
			Math.max(0., Math.min(.95, e.feedback)), Math.max(0., Math.min(1., e.wet)));
	}

	override function unbind(e:Delay, source:SourceHandle):Void audio.setSourceDelay(source, false, .25, 0., 0.);

	override function tailDuration(e:Delay):Float {
		if (e.wet <= 0.)
			return 0.;

		final delay = Math.max(.001, Math.min(2., e.seconds));
		final feedback = Math.max(0., Math.min(.95, e.feedback));

		// estimate when feedback falls below -60 dB before the manager caps the tail
		return feedback == 0. ? delay : delay * (1. + Math.ceil(Math.log(.001) / Math.log(feedback)));
	}
}

private class EqualizerEffect extends EffectDriver<Equalizer> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:Equalizer, source:SourceHandle):Void {
		final enabled = e.lowGainDb != 0. || e.midGainDb != 0. || e.highGainDb != 0.;

		audio.setSourceEqualizer(source, enabled, e.lowGainDb, e.midGainDb, e.highGainDb,
			e.lowHz, e.midHz, e.highHz, e.midQ);
	}

	override function unbind(e:Equalizer, source:SourceHandle):Void audio.setSourceEqualizer(source, false, 0., 0., 0., 200., 1000., 6000., .707);
}

private class HighPassEffect extends EffectDriver<HighPass> {
	final audio:QueueDriver;

	public function new(audio:QueueDriver) {
		super();

		this.audio = audio;
	}

	override function apply(e:HighPass, source:SourceHandle):Void audio.setSourceHighPass(source, true, e.cutoffHz, e.q);

	override function unbind(e:HighPass, source:SourceHandle):Void audio.setSourceHighPass(source, false, 80., .707);
}
#end
