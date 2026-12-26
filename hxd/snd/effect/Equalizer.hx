package hxd.snd.effect;

/** Three-band equalizer: low/high shelving filters and a parametric peak. */
class Equalizer extends hxd.snd.Effect {
	public var lowGainDb:Float = 0.;
	public var midGainDb:Float = 0.;
	public var highGainDb:Float = 0.;
	public var lowHz:Float = 200.;
	public var midHz:Float = 1000.;
	public var highHz:Float = 6000.;
	public var midQ:Float = .707;

	public function new(?lowGainDb:Float = 0., ?midGainDb:Float = 0., ?highGainDb:Float = 0.) {
		super("equalizer");

		this.lowGainDb = lowGainDb;
		this.midGainDb = midGainDb;
		this.highGainDb = highGainDb;
	}
}
