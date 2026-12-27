package hxd;

#if bael
import bael.EventType;
import bael.Event as LEvent;
import bael.Platform as LPlatform;
import bael.Surface as LSurface;
import bael.cursor.Cursor as LCursor;
#end

enum Platform {
	IOS;
	Android;
	WebGL;
	PC;
	Console;
	FlashPlayer;
}

enum SystemValue {
	IsTouch;
	IsWindowed;
	IsMobile;
}

enum KeyboardLayout {
	QWERTY;
	AZERTY;
	QWERTZ;
	QZERTY;
	Unknown;
}

//@:coreApi
class System {

	public static var width(get,never) : Int;
	public static var height(get, never) : Int;
	public static var lang(get, never) : String;
	public static var platform(get, null) : Platform;
	public static var screenDPI(get,never) : Float;
	public static var setCursor = setNativeCursor;
	public static var allowTimeout(get, set) : Bool;
	public static var BACKGROUND_WINDOW = false;

	/** Runs frames during native Windows move and resize drags when using Bael. **/
	public static var liveWindowResize : Bool = true;

	static var loopFunc : Void -> Void;
	static var dismissErrors = false;
	static var firstFramePresented = false;
	static var displayReady = false;
	static var displayReadyCallbacks : Array<Void -> Void> = [];
	#if bael
	static var pollingWindowEvents = false;
	static var renderingLiveWindowFrame = false;
	static var eventWatchThread : sys.thread.Thread;
	static var queuedEvent = new LEvent();
	#end

	public static var delayWindowUntilFirstFrame = true;

	#if !usesys
	static var sentinel : hl.UI.Sentinel;
	static var reportingError = false;
	@:hlNative("?ui", "ui_watchdog_start")
	static function startWatchdog(timeout:Float):hl.UI.SentinelHandle return null;
	@:hlNative("?ui", "ui_error_report")
	static function showErrorReport(title:hl.Bytes, message:hl.Bytes, details:hl.Bytes):Int return 0;
	#end
	#if ( target.threaded && (haxe_ver >= 4.2) )
	static var mainThread : sys.thread.Thread;
	#end

	// -- HL
	static var currentNativeCursor : hxd.Cursor = Default;
	static var currentCustomCursor : hxd.Cursor.CustomCursor;
	static var cursorVisible = true;

	public static var allowLCID : Bool = false;
	static var lcidMapping = [ "zh-TW" => "zh-TW", "zh-HK" => "zh-TW", "zh-MO" => "zh-TW" ];

	public static function getCurrentLoop() : Void -> Void {
		return loopFunc;
	}

	public static function setLoop( f : Void -> Void ) : Void {
		loopFunc = f;
	}

	#if bael
	static function processWindowEvent( event : LEvent ) {
		if( sys.thread.Thread.current() != eventWatchThread || !pollingWindowEvents || !liveWindowResize )
			return;

		// sdl marks the expose events sent by its native move and resize loop
		if( event.type != WindowState || event.state != Expose || event.value != 1 )
			return;
		if( renderingLiveWindowFrame || @:privateAccess HWindow.suppressWindowEventWatch )
			return;

		renderingLiveWindowFrame = true;
		try {
			if( @:privateAccess HWindow.syncLiveWindowSize(event.windowId) ) {
				timeoutTick();
				if( loopFunc != null ) loopFunc();
				renderFrame();
			}
		} catch( e : Dynamic ) {
			renderingLiveWindowFrame = false;
			throw e;
		}
		renderingLiveWindowFrame = false;
	}

	static function pollWindowEvent() : Bool {
		pollingWindowEvents = true;
		var received;
		try {
			received = LPlatform.pollEvent(queuedEvent);
		} catch( e : Dynamic ) {
			pollingWindowEvents = false;
			throw e;
		}
		pollingWindowEvents = false;
		return received;
	}
	#end

	static function mainLoop() {
		var engine = h3d.Engine.getCurrent();
		if( engine != null && engine.ready ) {
			engine.driver.upscaling.lowLatencySleep();
			engine.driver.upscaling.latencyMarker(SimulationStart);
		}

		// process events
		#if usesys
		haxe.System.emitEvents(@:privateAccess HWindow.dispatchEvent);
		#elseif bael
		while( pollWindowEvent() ) {
			var handled = @:privateAccess HWindow.dispatchEvent(queuedEvent);
			if( queuedEvent.type == Quit && handled )
				break;
		}
		@:privateAccess HWindow.processRelativeMouseEvents();
		#end

		// loop
		timeoutTick();
		if( loopFunc != null ) loopFunc();

		renderFrame();
	}

	static function renderFrame() {
		// present
		final cur = h3d.Engine.getCurrent();
		if( cur != null && cur.ready ) {
			#if hl_profile
			hl.Profile.event(-1); // pause
			#end
			presentFrame(cur);
			#if hl_profile
			hl.Profile.event(0); // next frame
			hl.Profile.event(-2); // resume
			#end
		}
	}

	public static dynamic function createWindow() {
		var width = 800;
		var height = 600;
		var size = haxe.macro.Compiler.getDefine("windowSize");
		var title = haxe.macro.Compiler.getDefine("windowTitle");
		var fixed = haxe.macro.Compiler.getDefine("windowFixed") == "1";
		if( title == null )
			title = "";
		if( size != null ) {
			var p = size.split("x");
			width = Std.parseInt(p[0]);
			height = Std.parseInt(p[1]);
		}
		var window = new Window(title, width, height, { fixed: fixed, hidden: delayWindowUntilFirstFrame, background: BACKGROUND_WINDOW });
		#if (bael && windowIcon)
		window.setIconICO(hxd.res.Embed.windowIcon());
		#end

		return window;
	}

	public static function isDisplayReady() {
		return displayReady || !delayWindowUntilFirstFrame;
	}

	public static function onDisplayReady( callback : Void -> Void ) {
		if( isDisplayReady() )
			callback();
		else
			displayReadyCallbacks.push(callback);
	}

	public static function presentFrame( engine : h3d.Engine ) {
		var trace = MintaTrace.enabled();
		if( trace ) MintaTrace.begin("gpu", "Present");
		try {
			engine.driver.present();
		} catch(e:Dynamic) {
			if( trace ) MintaTrace.end("gpu");
			throw e;
		}
		if( trace ) MintaTrace.end("gpu");
		@:privateAccess engine.updateFps();
		markFirstFramePresented();
	}

	static function markFirstFramePresented() {
		if( firstFramePresented )
			return;
		firstFramePresented = true;
		var w = HWindow.getInstance();
		if( w == null || w.visible )
			markDisplayReady();
		else
			w.visible = true;
	}

	public static function notifyWindowShown() {
		if( firstFramePresented )
			markDisplayReady();
	}

	static function markDisplayReady() {
		if( displayReady )
			return;
		displayReady = true;
		hxd.snd.Manager.resumeAfterFirstFrame();
		var callbacks = displayReadyCallbacks;
		displayReadyCallbacks = [];
		for( callback in callbacks )
			callback();
	}

	public static function start( init : Void -> Void ) : Void {
		#if usesys
		if( !haxe.System.init() ) return;
		@:privateAccess Window.inst = new Window("", haxe.System.width, haxe.System.height);
		init();

		#else
		timeoutTick();
		#if bael
		LPlatform.init(GraphicsDriverConfig.getBaelPreferred(), GraphicsDriverConfig.getBaelSupported());
		GraphicsDriverConfig.setFromBael(LPlatform.graphicsDriver);
		@:privateAccess Window.initChars();
		#end

		@:privateAccess Window.inst = createWindow();
		#if bael
		eventWatchThread = sys.thread.Thread.current();
		if( Sys.systemName() == "Windows" )
			LPlatform.addEventWatchListener(processWindowEvent);
		#end

		init();
		#end
		timeoutTick();
		haxe.Timer.delay(runMainLoop, 0);
	}

	static function isAlive() {
		#if usesys
		return true;
		#else
		return HWindow.hasWindow();
		#end
	}

	static function runMainLoop() {
		#if (haxe_ver >= 4.1)
		var reportError = function(e:Dynamic) reportError((e is haxe.Exception)?e:new haxe.Exception(Std.string(e),null,e));
		#else
		var reportError = function(e) reportError(e);
		#end
		#if ( target.threaded && (haxe_ver >= 4.2) && nipa_unsafe_events)
		var eventRecycle = [];
		#end
		while( isAlive() ) {
			#if !nipa_no_error_trap
			try {
				hl.Api.setErrorHandler(reportError); // set exception trap
			#end
				#if ( haxe_ver >= 5 )
				haxe.EventLoop.getThreadLoop(mainThread).loopOnce();
				#elseif ( target.threaded && (haxe_ver >= 4.2) )
				// Due to how 4.2+ timers work, instead of MainLoop, thread events have to be updated.
				// Unsafe events rely on internal implementation of EventLoop, but utilize the recycling feature
				// which in turn provides better optimization.
				#if nipa_unsafe_events
				@:privateAccess mainThread.events.__progress(Sys.time(), eventRecycle);
				#else
				mainThread.events.progress();
				#end
				#else
				@:privateAccess haxe.MainLoop.tick();
				#end

				mainLoop();
			#if !nipa_no_error_trap
			} catch( e : Dynamic ) {
				hl.Api.setErrorHandler(null);
			}
			#end
			#if hot_reload
			if( check_reload() ) onReload();
			#end
		}
		var engine = h3d.Engine.getCurrent();
		if( engine != null )
			engine.driver.upscaling.dispose();
		#if (bael && (nipa_native_jobs || nipa_native_sprite_jobs || nipa_native_world_culling))
		bael.internal.NativeJobs.stop();
		#end
		Sys.exit(0);
	}

	#if hot_reload
	@:hlNative("std","sys_check_reload")
	static function check_reload( ?debug : hl.Bytes ) return false;
	#end

	/**
		onReload() is called when app hot reload is enabled with -D hot-reload and is also enabled when running minta.
		The later can be done by running `hl --hot-reload` or by setting hotReload:true in VSCode launch props.
	**/
	public dynamic static function onReload() {}

	public dynamic static function reportError( e : Dynamic ) {
		#if (haxe_ver >= 4.1)
		var exc = Std.downcast(e, haxe.Exception);
		var stack = haxe.CallStack.toString(exc != null ? exc.stack : haxe.CallStack.exceptionStack(true));
		#else
		var stack = haxe.CallStack.toString(haxe.CallStack.exceptionStack());
		#end

		var err = try Std.string(e) catch( _ : Dynamic ) "????";
		#if usesys
		haxe.System.reportError(err + stack);
		#else
		try Sys.stderr().writeString( err + stack + "\r\n" ) catch( e : Dynamic ) {};

		if( dismissErrors )
			return;

		if( isAI() )
			Sys.exit(1);

		if( reportingError )
			return;
		#if ( target.threaded && (haxe_ver >= 4.2) )
		if( mainThread != null && sys.thread.Thread.current() != mainThread )
			return;
		#end

		reportingError = true;
		var wasPaused = sentinel == null || sentinel.pause;
		if( sentinel != null ) sentinel.pause = true;
		#if (bael && !multidriver)
		var window = HWindow.getInstance();
		var prevMouseMode = window?.mouseMode;
		#end
		var result = 0;
		try {
			#if (bael && !multidriver)
			// release captured input while the native diagnostic dialog is open
			if( window != null ) window.mouseMode = Absolute;
			#end
			result = try @:privateAccess showErrorReport("Uncaught Exception".toUtf8(), err.toUtf8(), stack.toUtf8()) catch( _ : Dynamic ) 0;
			// older runtimes still only provide the Windows log window
			if( result == 0 && Sys.systemName() == "Windows" ) {
				var f = new hl.UI.WinLog("Uncaught Exception", 500, 400);
				f.setTextContent(err + "\n" + stack);
				var accept = new hl.UI.Button(f, "Continue");
				accept.onClick = function() { result = 1; hl.UI.stopLoop(); };
				var ignore = new hl.UI.Button(f, "Ignore all");
				ignore.onClick = function() { result = 2; hl.UI.stopLoop(); };
				var exit = new hl.UI.Button(f, "Exit");
				exit.onClick = function() { result = 3; hl.UI.stopLoop(); };
				while( hl.UI.loop(true) != Quit ) {}
				f.destroy();
			}
		} catch( dialogError : Dynamic ) {
			try Sys.stderr().writeString("Could not display error report: " + Std.string(dialogError) + "\n") catch( _ : Dynamic ) {};
		}
		#if (bael && !multidriver)
		if( window != null && window == HWindow.getInstance() && prevMouseMode != null ) {
			try window.mouseMode = prevMouseMode catch( _ : Dynamic ) {};
		}
		#end
		if( sentinel != null ) sentinel.pause = wasPaused;
		reportingError = false;
		if( result == 2 ) dismissErrors = true;
		if( result == 3 ) Sys.exit(1);
		#end
	}

	public static function setNativeCursor( c : hxd.Cursor ) : Void {
		#if bael
		if( c.equals(currentNativeCursor) )
			return;
		currentNativeCursor = c;
		currentCustomCursor = null;
		if( c == Hide ) {
			cursorVisible = false;
			LCursor.show(false);
			return;
		}
		var cur : LCursor;
		switch( c ) {
		case Default:
			cur = LCursor.createSystem(Arrow);
		case Button:
			cur = LCursor.createSystem(Hand);
		case Move:
			cur = LCursor.createSystem(SizeALL);
		case TextInput:
			cur = LCursor.createSystem(IBeam);
		case ResizeNS:
			cur = LCursor.createSystem(SizeNS);
		case ResizeWE:
			cur = LCursor.createSystem(SizeWE);
		case ResizeNWSE:
			cur = LCursor.createSystem(SizeNWSE);
		case ResizeNESW:
			cur = LCursor.createSystem(SizeNESW);
		case Callback(_), Hide:
			throw "assert";
		case Custom(c):
			if( c.alloc == null ) {
				c.alloc = new Array();
				#if bael
				c.allocSurfaces = new Array();
				c.allocPixels = new Array();
				#end
				for ( frame in c.frames ) {
					var pixels = frame.getPixels();
					pixels.convert(BGRA);
					#if bael
					if (c.offsetX < 0 || c.offsetX >= pixels.width || c.offsetY < 0 || c.offsetY >= pixels.height) {
						throw "SDL3 does not allow creation of cursors with offset outside of cursor image bounds.";
					}
					var surf = LSurface.fromBGRA(pixels.bytes, pixels.width, pixels.height);
					c.alloc.push(LCursor.create(surf, c.offsetX, c.offsetY));
					c.allocSurfaces.push(surf);
					c.allocPixels.push(pixels);
					#end
				}
			}
			if ( c.frames.length > 1 ) {
				currentCustomCursor = c;
				c.reset();
			}
			cur = c.alloc[c.frameIndex];
		}
		cur.set();
		if( !cursorVisible ) {
			cursorVisible = true;
			LCursor.show(true);
		}
		#end
	}

	#if bael
	static function updateCursor() : Void {
		if (currentCustomCursor != null)
		{
			var change = currentCustomCursor.update(hxd.Timer.elapsedTime);
			if (change != -1) {
				currentCustomCursor.alloc[change].set();
			}
		}
	}
	#end

	#if (hl_ver < version("1.12.0"))
	public static function getClipboardText() : String {
		return null;
	}

	public static function setClipboardText(text:String) : Bool {
		return false;
	}
	#elseif bael
	public static function getClipboardText() : String {
		return LPlatform.getClipboardText();
	}

	public static function setClipboardText(text:String) : Bool {
		return LPlatform.setClipboardText(text);
	}
	#else
	public static function getClipboardText() : String {
		return hl.UI.getClipboardText();
	}

	public static function setClipboardText(text:String) : Bool {
		return hl.UI.setClipboardText(text);
	}
	#end

	static var _isAI : Null<Bool>;
	public static function isAI() : Bool {
		if( _isAI == null ) _isAI = Sys.getEnv("AI_AGENT") != null;
		return _isAI;
	}

	public static function getDeviceName() : String {
		#if usesys
		return haxe.System.name;
		#elseif bael
		return "PC/" + LPlatform.getDevices()[0];
		#else
		return "PC/Commandline";
		#end
	}

	public static function getDefaultFrameRate() : Float {
		#if bael
		var win = HWindow.getInstance();
		if( win != null ) {
			var mode = win.getCurrentDisplaySetting();
			if( mode != null && mode.refreshRate > 0 )
				return mode.refreshRate;
		}
		#end
		return 60.;
	}

	public static function getValue( s : SystemValue ) : Bool {
		return switch( s ) {
		#if !usesys
		case IsWindowed:
			platform == PC;
		case IsMobile:
			platform == IOS || platform == Android;
		case IsTouch:
			// TODO: check PC touch screens?
			platform == IOS || platform == Android;
		#end
		default:
			return false;
		}
	}

	public static function exit() : Void {
		#if (bael && (nipa_native_jobs || nipa_native_sprite_jobs || nipa_native_world_culling))
		bael.internal.NativeJobs.stop();
		#end
		try {
			Sys.exit(0);
		} catch( e : Dynamic ) {
			// access violation sometimes ?
			exit();
		}
	}

	public static function openURL( url : String ) : Void {
		switch Sys.systemName() {
			case 'Windows': Sys.command('start ${url}');
			case 'Linux': Sys.command('xdg-open ${url}');
			case 'Mac': Sys.command('open ${url}');
			case 'Android' | 'iOS' | 'tvOS':
			default:
		}
	}

	@:hlNative("std","sys_locale") static function sys_locale() : hl.Bytes { return null; }

	static var _lang : String;
	static function get_lang() : String {
		if( _lang == null ) {
			var loc = getLocale();
			if( allowLCID && lcidMapping.exists(loc) )
				_lang = lcidMapping[loc];
			else
				_lang = loc.split("-")[0];
		}
		return _lang;
	}

	/**
	 * Returns the locale including region code ()
	**/
	static var _loc : String;
	public static function getLocale() {
		if( _loc == null ) {
			var str = @:privateAccess Sys.makePath(sys_locale());
			if( str == null ) str = "en";
			_loc = ~/[.@]/g.split(str)[0];
			_loc = ~/_/g.replace(_loc, "-");
		}
		return _loc;
	}

	/**
		The value isn't reliable on SDL when used without a window.
	**/
	public static function getKeyboardLayout() : KeyboardLayout {
		var layoutStr = null;
		#if bael
		layoutStr = LPlatform.detectKeyboardLayout();
		#end
		return switch(layoutStr) {
			case "qwerty": QWERTY;
			case "azerty": AZERTY;
			case "qwertz": QWERTZ;
			case "qzerty": QZERTY;
			case null, _: Unknown;
		};
	}

	public static dynamic function onKeyboardLayoutChange() : Void {}

	// getters

	#if usesys
	static function get_width() : Int return haxe.System.width;
	static function get_height() : Int return haxe.System.height;
	static function get_platform() : Platform return Console;
	#elseif bael
	#if (hl_ver >= version("1.12.0"))
	static function get_width() : Int return LPlatform.getScreenWidth(@:privateAccess Window.inst.window);
	static function get_height() : Int return LPlatform.getScreenHeight(@:privateAccess Window.inst.window);
	#else
	static function get_width() : Int return LPlatform.getScreenWidth();
	static function get_height() : Int return LPlatform.getScreenHeight();
	#end
	static function get_platform() : Platform {
		if (platform == null)
			platform = switch Sys.systemName() {
						case 'Windows' | 'Linux'| 'Mac': PC;
						case 'iOS' | 'tvOS': IOS;
						case 'Android': Android;
						default: PC;
					}
		return platform;
	}
	#else
	static function get_width() : Int return 800;
	static function get_height() : Int return 600;
	static function get_platform() : Platform return PC;
	#end

	static function get_screenDPI() : Int return 72; // TODO

	public static function timeoutTick() : Void @:privateAccess {
		#if !usesys
		if( sentinel != null ) sentinel.tick();
		#end
	}

	static function get_allowTimeout() @:privateAccess {
		#if usesys
		return false;
		#else
		return sentinel != null && !sentinel.pause;
		#end
	}

	static function set_allowTimeout(b) @:privateAccess {
		#if usesys
		return false;
		#else
		if( sentinel == null ) return false;
		sentinel.pause = !b;
		return b;
		#end
	}

	static function __init__() {
		#if !usesys
		#if (haxe_ver >= 4.1)
		var reportError = function(e:Dynamic) reportError((e is haxe.Exception)?e:new haxe.Exception(Std.string(e),null,e));
		#else
		var reportError = function(e) reportError(e);
		#end
		hl.Api.setErrorHandler(reportError); // initialization error
		var watchdog = try startWatchdog(30) catch( _ : Dynamic ) null;
		sentinel = watchdog == null ? new hl.UI.Sentinel(30, function() throw "Program timeout (infinite loop?)") : cast watchdog;
		#end
		#if ( target.threaded && (haxe_ver >= 4.2) )
		mainThread = sys.thread.Thread.current();
		#end
	}

	#if bael
	@:keep static var _ = {
		haxe.MainLoop.add(timeoutTick, -1).isBlocking = false;
		haxe.MainLoop.add(updateCursor, -1).isBlocking = false;
	}
	#end

}
