package h2d;

/**
	Displays a single bitmap Tile on the screen.

	It is a most primitive Drawable and easiest to use, but vastly inferior to others in terms of performance when used for rendering of many tiles.
	When dealing with many images at once, it is recommended to use batched renderers, like `h2d.SpriteBatch` or `h2d.TileGroup`.
**/
class Bitmap extends Drawable {

	/**
		The tile to display. See `h2d.Tile` documentation for details.
		If the tile is null, a pink 5x5 bitmap will be displayed instead.
	**/
	public var tile(default,set) : Tile;

	/**
		If set, rescale the tile to match the given width, keeping the aspect ratio unless `height` is also set.

		Note that both `width` and `height` are `null` by default and in order to retrieve bitmap dimensions with
		scaling accurately, call `getSize` method or address `tile.width/height` to get unscaled dimensions.
	**/
	public var width(default,set) : Null<Float>;

	/**
		If set, rescale the tile to match the given height, keeping the aspect ratio unless `width` is also set.

		Note that both `width` and `height` are `null` by default and in order to retrieve bitmap dimensions with
		scaling accurately, call `getSize` method or address `tile.width/height` to get unscaled dimensions.
	**/
	public var height(default,set) : Null<Float>;

	var watchedTile : Tile;
	var nextCullingUser : Bitmap;
	var prevCullingUser : Bitmap;

	/**
		Create a Bitmap with specified tile and parent object.
		@param tile A Tile that should be rendered by this Bitmap.
		@param parent An optional parent `h2d.Object` instance to which Bitmap adds itself if set.
	**/
	public function new( ?tile : Tile, ?parent : h2d.Object ) {
		super(parent);
		this.tile = tile;
	}

	override function getBoundsRec( relativeTo : Object, out : h2d.col.Bounds, forSize : Bool ) {
		super.getBoundsRec(relativeTo, out, forSize);
		if( tile != null ) {
			if( width == null && height == null )
				addBounds(relativeTo, out, tile.dx, tile.dy, tile.width, tile.height);
			else
				addBounds(relativeTo, out, tile.dx, tile.dy, width != null ? width : tile.width * height / tile.height, height != null ? height : tile.height * width / tile.width);
		}
	}

	function set_width(w) {
		if( width == w ) return w;
		width = w;
		onContentChanged();
		return w;
	}

	function set_height(h) {
		if( height == h ) return h;
		height = h;
		onContentChanged();
		return h;
	}

	function set_tile(t) {
		if( tile == t ) return t;
		unwatchTile();
		tile = t;
		onContentChanged();
		return t;
	}

	override function getOwnCullingBounds(out:h2d.col.Bounds):Bool {
		if( Type.getClass(this) != Bitmap || !allocated ) return false;

		var t = tile;
		if( t == null ) {
			if( width != null || height != null ) return false;
			out.set(0, 0, 5, 5);
			return true;
		}

		if( watchedTile == null ) {
			watchedTile = t;
			nextCullingUser = t.cullingUsers;
			if( nextCullingUser != null ) nextCullingUser.prevCullingUser = this;
			t.cullingUsers = this;
		}

		var w = width != null ? width : height != null ? t.width * height / t.height : t.width;
		var h = height != null ? height : width != null ? t.height * width / t.width : t.height;
		out.addPos(t.dx, t.dy);
		out.addPos(t.dx + w, t.dy + h);
		return Math.isFinite(w) && Math.isFinite(h);
	}

	function unwatchTile() {
		if( watchedTile == null ) return;

		if( prevCullingUser == null ) watchedTile.cullingUsers = nextCullingUser;
		else prevCullingUser.nextCullingUser = nextCullingUser;
		if( nextCullingUser != null ) nextCullingUser.prevCullingUser = prevCullingUser;
		prevCullingUser = nextCullingUser = null;
		watchedTile = null;
	}

	override function onAdd() {
		super.onAdd();
		invalidateCullingBounds();
	}

	override function onRemove() {
		unwatchTile();
		invalidateCullingBounds();
		super.onRemove();
	}

	override function draw( ctx : RenderContext ) {
		if( width == null && height == null ) {
			emitTile(ctx,tile);
			return;
		}
		if( tile == null ) tile = h2d.Tile.fromColor(0xFF00FF);
		var ow = tile.width;
		var oh = tile.height;
		@:privateAccess {
			tile.width = width != null ? width : ow * height / oh;
			tile.height = height != null ? height : oh * width / ow;
		}
		emitTile(ctx,tile);
		@:privateAccess {
			tile.width = ow;
			tile.height = oh;
		}
	}

}
