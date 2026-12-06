class Fullscreen extends SampleApp {

	override function init() {
		super.init();
		addButton("Toggle FullScreen", function() {
			engine.fullScreen = !engine.fullScreen;
		});
		addButton("Borderless Fixed FullScreen", function() {
			engine.fullScreenMode = WindowedFullscreen;
			engine.fullScreen = true;
		});
		addButton("Borderless FullScreen", function() {
			engine.fullScreenMode = DesktopFullscreen;
			engine.fullScreen = true;
		});
		addButton("Exclusive FullScreen", function() {
			engine.fullScreenMode = ExclusiveFullscreen;
			engine.fullScreen = true;
		});
		#if (hl && bael)
		var window = hxd.Window.getInstance();
		addButton("Lock current aspect ratio", function() window.lockAspectRatio());
		addButton("Lock to 16:9", function() window.lockAspectRatio(16 / 9));
		addButton("Allow 4:3 to 16:9", function() window.setAspectRatio(4 / 3, 16 / 9));
		addButton("Unlock aspect ratio", function() window.unlockAspectRatio());
		addCheck("Live window resize", function() return hxd.System.liveWindowResize,
			function(value) hxd.System.liveWindowResize = value);
		#end
		addButton("Error Message Test", function() throw "Error!");

		if( hxd.System.allowTimeout )
			addButton("Infinite loop test", function() while(true) {});
	}

	static function main() {
		new Fullscreen();
	}
}
