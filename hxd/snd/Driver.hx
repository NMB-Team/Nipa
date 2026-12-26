package hxd.snd;

#if usesys
typedef SourceHandle = haxe.AudioTypes.SourceHandle;
typedef BufferHandle = haxe.AudioTypes.BufferHandle;
#elseif (bael && (hl || js))
typedef SourceHandle = bael.audio.AudioTypes.SourceHandle;
typedef BufferHandle = bael.audio.AudioTypes.BufferHandle;
#else
// headless targets can build without an audio device
typedef SourceHandle = Dynamic;
typedef BufferHandle = Dynamic;
#end

class EffectDriver<T> {
	public function new() {}

	public function acquire () : Void {};
	public function release () : Void {};
	public function update  (e : T) : Void {};
	public function bind    (e : T, source : SourceHandle) : Void {};
	public function apply   (e : T, source : SourceHandle) : Void {};
	public function unbind  (e : T, source : SourceHandle) : Void {};
	/** Additional audible time after input PCM ends; zero by default. */
	public function tailDuration(e:T):Float return 0.;
}

enum DriverFeature {
	MasterVolume;
}

interface Driver {
	public function hasFeature           (d : DriverFeature) : Bool;
	public function setMasterVolume      (value : Float) : Void;
	public function setListenerParams    (position : h3d.Vector, direction : h3d.Vector, up : h3d.Vector, ?velocity : h3d.Vector) : Void;

	public function createSource         () : SourceHandle;
	public function playSource           (source : SourceHandle) : Void;
	public function stopSource           (source : SourceHandle) : Void;
	public function setSourceVolume      (source : SourceHandle, value : Float) : Void;
	public function destroySource        (source : SourceHandle) : Void; 

	public function createBuffer         () : BufferHandle;
	public function setBufferData        (buffer : BufferHandle, data : haxe.io.Bytes, size : Int, format : Data.SampleFormat, channelCount : Int, samplingRate : Int) : Void;
	public function destroyBuffer        (buffer : BufferHandle) : Void;

	public function queueBuffer          (source : SourceHandle, buffer : BufferHandle, sampleStart : Int, endOfStream : Bool) : Void;
	public function unqueueBuffer        (source : SourceHandle, buffer : BufferHandle) : Void;
	public function getProcessedBuffers  (source : SourceHandle) : Int;
	public function getPlayedSampleCount (source : SourceHandle) : Int;

	public function update  () : Void;
	public function dispose () : Void;

	public function getEffectDriver(type : String) : EffectDriver<Dynamic>;
}