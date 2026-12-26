package hxd.snd.effect;

/** Feedback delay. Time in seconds; feedback and wet mix in [0, 1]. */
class Delay extends hxd.snd.Effect {
	public var seconds:Float;
	public var feedback:Float;
	public var wet:Float;

	public function new(seconds:Float = .25, feedback:Float = .35, wet:Float = .3) {
		super("delay");

		this.seconds = seconds;
		this.feedback = feedback;
		this.wet = wet;
	}
}
