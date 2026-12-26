package hxd.snd.effect;

/** Second-order high-pass filter, with cutoff frequency in Hz and Q. */
class HighPass extends hxd.snd.Effect {
	public var cutoffHz:Float;
	public var q:Float;

	public function new(cutoffHz:Float = 80., q:Float = .707) {
		super("highpass");

		this.cutoffHz = cutoffHz;
		this.q = q;
	}
}
