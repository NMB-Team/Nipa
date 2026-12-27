package h2d;

import h2d.RenderContext;
import h2d.impl.BatchDrawState;
import h2d.impl.QuadInstances;
#if (hl && bael && nipa_native_sprite_jobs)
import bael.internal.NativeJobs;
#end

/** Identifies one attachment to a SpriteBatch. */
@:allow(h2d.SpriteBatch)
class SpriteHandle {
	final owner : SpriteBatch;
	public final slot : Int;
	public final generation : Int;

	@:allow(h2d.SpriteBatch)
	private function new(owner, slot, generation) {
		this.owner = owner;
		this.slot = slot;
		this.generation = generation;
	}
}

@:access(h2d.SpriteBatch)
@:access(h2d.SpriteBatch.BatchElement)
private class ElementsIterator {
	var batch : SpriteBatch;
	var element : BatchElement;
	var step : Int;

	public inline function new(batch:SpriteBatch, step:Int) {
		this.batch = batch;
		this.step = step;
		element = batch.elementAt(step > 0 ? batch.orderStart : batch.orderEnd - 1, step);
	}

	public inline function hasNext() return element != null;

	public inline function next() {
		var current = element;
		element = batch.elementAt(current.orderIndex + step, step);
		return current;
	}
}

/**
	A base class for `SpriteBatch` elements which can be extended with custom logic.

	See `BasicElement` as an example of custom element logic.
**/
@:allow(h2d.SpriteBatch)
@:access(h2d.SpriteBatch)
@:access(h2d.SpriteBatch.SpriteHandle)
class BatchElement {
	/**
		Element X position.
	**/
	@:isVar public var x(default, set) : Float = 0;
	/**
		Element Y position.
	**/
	@:isVar public var y(default, set) : Float = 0;
	/**
		Shortcut to set both `BatchElement.scaleX` and `BatchElement.scaleY` at the same time.

		Equivalent to `el.scaleX = el.scaleY = scale`.
	**/
	public var scale(never,set) : Float;
	/**
		X-axis scaling factor of the element.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	@:isVar public var scaleX(default, set) : Float = 1;
	/**
		Y-axis scaling factor of the element.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	@:isVar public var scaleY(default, set) : Float = 1;
	/**
		Element rotation in radians.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	@:isVar public var rotation(default, set) : Float = 0;
	/**
		Red tint value (0...1 range) of the element.
	**/
	@:isVar public var r(default, set) : Float = 1;
	/**
		Green tint value (0...1 range) of the element.
	**/
	@:isVar public var g(default, set) : Float = 1;
	/**
		Blue tint value (0...1 range) of the element.
	**/
	@:isVar public var b(default, set) : Float = 1;
	/**
		Alpha value of the element.
	**/
	@:isVar public var a(default, set) : Float = 1;
	/**
		The Tile that supplies the element's geometry and texture.
	**/
	@:isVar public var t(default, set) : Tile;
	/**
		The order it is drawn on screen.

		The `hasZOrder` bool must be `true` on `SpriteBatch` for this to take effect.
	**/
	public var zOrder(default,set) : Float;
	/**
		Alpha value of the element.
		Alias of `BatchElement.a`.
	**/
	public var alpha(get,set) : Float;
	/**
		If set to `false`, element will not be rendered.
	**/
	@:isVar public var visible(default, set) : Bool = true;
	/**
		Reference to parent SpriteBatch instance.
	**/
	public var batch(default, null) : SpriteBatch;

	var slot = -1;
	var orderIndex = -1;

	/** The handle remains valid until the element leaves this batch. */
	public function getHandle():SpriteHandle {
		return batch == null ? null : new SpriteHandle(batch, slot, batch.generations[slot]);
	}

	/**
		Create a new BatchElement instance with provided Tile.
		@param t The tile used to render this BatchElement.
	**/
	public function new( t : Tile ) {
		this.t = t;
	}

	inline function set_x(v:Float) {
		if( batch != null && x != v ) batch.markDirty(slot, SpriteBatch.TRANSFORM_DIRTY);
		return x = v;
	}

	inline function set_y(v:Float) {
		if( batch != null && y != v ) batch.markDirty(slot, SpriteBatch.TRANSFORM_DIRTY);
		return y = v;
	}

	inline function set_scaleX(v:Float) {
		if( batch != null && scaleX != v ) batch.markDirty(slot, SpriteBatch.TRANSFORM_DIRTY);
		return scaleX = v;
	}

	inline function set_scaleY(v:Float) {
		if( batch != null && scaleY != v ) batch.markDirty(slot, SpriteBatch.TRANSFORM_DIRTY);
		return scaleY = v;
	}

	inline function set_rotation(v:Float) {
		if( batch != null && rotation != v ) batch.markDirty(slot, SpriteBatch.TRANSFORM_DIRTY);
		return rotation = v;
	}

	inline function set_r(v:Float) {
		if( batch != null && r != v ) batch.markDirty(slot, SpriteBatch.COLOR_DIRTY);
		return r = v;
	}

	inline function set_g(v:Float) {
		if( batch != null && g != v ) batch.markDirty(slot, SpriteBatch.COLOR_DIRTY);
		return g = v;
	}

	inline function set_b(v:Float) {
		if( batch != null && b != v ) batch.markDirty(slot, SpriteBatch.COLOR_DIRTY);
		return b = v;
	}

	inline function set_a(v:Float) {
		if( batch != null && a != v ) batch.markDirty(slot, SpriteBatch.COLOR_DIRTY);
		return a = v;
	}

	inline function set_t(v:Tile) {
		if( batch != null && t != v ) batch.markDirty(slot);
		return t = v;
	}

	inline function set_visible(v:Bool) {
		if( batch != null && visible != v ) batch.markDirty(slot);
		return visible = v;
	}

	inline function set_scale(v) {
		return scaleX = scaleY = v;
	}

	inline function get_alpha() {
		return a;
	}

	inline function set_alpha(v) {
		return a = v;
	}

	/**
		Set the zOrder. The `SpriteBatch.hasZOrder` must be `true` for this to work as intended.
		@param v The z-order of the `BatchElement`. The higher the z-order the closer it is to the screen.
	**/
	function set_zOrder(v) {
		this.zOrder = v;
		if (this.batch == null)
			return v;

		if( batch.hasZOrder ) batch.reorder(this);
		else batch.sorted = false;
		return v;
	}

	/**
		Override this method to perform custom logic per batch element.
		Update method called only if `SpriteBatch.hasUpdate` is set to `true`.
		@param at The elapsed time in seconds since last update from `RenderContext.elapsedTime`.
		@returns If method returns `false`, element will be removed from the SpriteBatch.
	**/
	@:dox(show)
	function update(et:Float) {
		return true;
	}

	/**
		Remove this BatchElement from the parent SpriteBatch instance.
	**/
	public function remove() {
		if( batch != null )
			batch.delete(this);
	}

}

/**
	A simple `BatchElement` that provides primitive simulation of velocity, friction and gravity.

	Parent `SpriteBatch` should have `SpriteBatch.hasUpdate` set to `true` in order for BasicElement to work properly.
**/
class BasicElement extends BatchElement {

	/**
		X-axis velocity of the element.
	**/
	public var vx : Float = 0.;
	/**
		Y-axis velocity of the element.
	**/
	public var vy : Float = 0.;
	/**
		The velocity friction.
		When not `1`, multiplies velocity by `pow(friction, dt * 60)`.
	**/
	public var friction : Float = 1.;
	/**
		The gravity applied to vertical velocity in pixels per second.
	**/
	public var gravity : Float = 0.;

	override function update(dt:Float) {
		vy += gravity * dt;
		x += vx * dt;
		y += vy * dt;
		if( friction != 1 ) {
			var p = Math.pow(friction, dt * 60);
			vx *= p;
			vy *= p;
		}
		return true;
	}

}

/**
	An active batched tile renderer.

	Compared to `TileGroup` which is expected to be used as a static geometry,
	SpriteBatch updates changed elements in CPU storage and reuses GPU instance records across cameras.
	Elements can be added, moved, and removed between draws.

	Sprites are rendered in element order. Compatible textures can share a draw call when the renderer supports it.
**/
class SpriteBatch extends Drawable {

	static inline var BLOCK_SHIFT = 6;
	static inline var BLOCK_SIZE = 1 << BLOCK_SHIFT;
	static inline var BLOCK_MASK = BLOCK_SIZE - 1;

	public static var bufferLoads:Int = 0;

	/**
		The Tile used as a base Texture to draw contents with.
	**/
	public var tile : Tile;
	/**
		Enables usage of rotation and scaling of SpriteBatch elements at the cost of extra calculus.

		Makes use of `BatchElement.scaleX`, `BatchElement.scaleY` and `BatchElement.rotation`.
	**/
	public var hasRotationScale : Bool = false;
	/**
		Enables usage of `update` method in SpriteBatch elements.
	**/
	public var hasUpdate(default, set) : Bool = false;
	/**
		Enables z-ordering on added BatchElements.

		Makes use of `BatchElement.zOrder`. Higher numbers of zOrder means the sprites will be drawn on top.
	**/
	public var hasZOrder : Bool = false;
	/**
		Get number of elements in this SpriteBatch
	**/
	public var length(get, null):Int;
	var count = 0;
	var elements : Array<BatchElement> = [];
	var generations : Array<Int> = [];
	var freeSlots : Array<Int> = [];
	// keep deletions as holes until a compaction pays for itself
	var order : Array<Int> = [];
	var orderStart = 0;
	var orderEnd = 0;
	var sorted = true;
	var linearOrder = true;
	var dirty : Array<Int> = [];
	static inline var COLOR_DIRTY = 1;
	static inline var TRANSFORM_DIRTY = 2;
	static inline var TILE_DIRTY = 4;
	static inline var ALL_DIRTY = COLOR_DIRTY | TRANSFORM_DIRTY | TILE_DIRTY;
	static inline var MAX_INSTANCE_RUNS = 1024;
	static inline var MAX_UPLOAD_RANGES = 128;

	var dirtySlots : Array<Int> = [];
	var textureIds : Array<Int> = [];
	var bounds : Array<Float> = [];
	var blockBounds : Array<Float> = [];
	var records = new hxd.FloatBuffer();
	var resident : h3d.Buffer;
	var compaction : h2d.impl.SpriteCompaction;
	var preferCompaction = false;
	var residentDirty : Array<Int> = [];
	var uploadRanges : Array<Int> = [];
	var residentAllDirty = false;
	var instanceRuns : Array<Int> = [];
	var instanceRunsReady = false;
	var selected : Array<Int> = [];
	var tileRevision = -1.;
	var updating : BatchElement;
	var resumeUpdate : BatchElement;
	var recordMode = 0;
	var storageChangeFrame = -1;
	var storageChangedSlots = 0;
	var slotsPrepared = 0;
	var primaryId = 0;
	var primaryCount = 0;
	var visibleCount = 0;
	var missingTextures = 0;
	var selectionSize = 0;
	var selectionValid = false;
	var selectionCulled = false;
	var selectionDirect = false;
	var selectionBounds = new h2d.col.Bounds();
	var tmpBuf : hxd.FloatBuffer;
	var buffer : Null<h3d.Buffer>;
	var state : BatchDrawState;
	var empty : Bool;
	var needsGeometry = true;
	var fullGeometry = false;
	var drawViewport = new h2d.col.Bounds();

	/**
		Create new SpriteBatch instance.
		@param t The Tile used as a base Texture to draw contents with.
		@param parent An optional parent `h2d.Object` instance to which SpriteBatch adds itself if set.
	**/
	public function new(t,?parent) {
		super(parent);
		tile = t;
		state = new BatchDrawState();
	}

	/**
		Adds a new BatchElement to the SpriteBatch.
		@param e The element to add.
		@param before When set, element will be added to the beginning of the element chain (rendered first). If `hasZOrder` is enabled, this is ignored.
	**/
	public function add(e:BatchElement, before=false) {
		detach(e);
		var index = hasZOrder ? findZOrder(e.zOrder) : before ? orderStart : orderEnd;
		var wasSorted = sorted;
		attach(e, index);
		if( hasZOrder && wasSorted && !Math.isNaN(e.zOrder) ) sorted = true;
		return e;
	}

	function findZOrder(z:Float):Int {
		if( count != 0 && elements[order[orderEnd - 1]].zOrder <= z ) return orderEnd;
		if( sorted && !Math.isNaN(z) ) {
			var low = orderStart;
			var high = orderEnd;
			while( low < high ) {
				var mid = low + ((high - low) >> 1);
				var probe = mid;
				while( probe < high && order[probe] < 0 ) probe++;
				if( probe < high && elements[order[probe]].zOrder <= z ) low = probe + 1;
				else high = mid;
			}
			return low;
		}

		var i = orderEnd;
		while( i > orderStart ) {
			var slot = order[--i];
			if( slot >= 0 && elements[slot].zOrder <= z ) return i + 1;
		}
		return orderStart;
	}

	inline function detach(e:BatchElement) {
		if( e.batch != null ) e.batch.delete(e);
	}

	function attach(e:BatchElement, index:Int) {
		var free = freeSlots.length;
		var slot : Int;
		if( free == 0 ) {
			slot = elements.length;
			generations.push(1);
			dirtySlots.push(0);
		} else {
			slot = freeSlots[free - 1];
			freeSlots.resize(free - 1);
		}

		elements[slot] = e;
		e.slot = slot;
		e.batch = this;
		insertOrder(e, index);
		markDirty(slot);
	}

	function insertOrder(e:BatchElement, index:Int) {
		var previous = elementAt(index - 1, -1);
		var following = elementAt(index, 1);
		if( sorted && (Math.isNaN(e.zOrder) || (previous != null && previous.zOrder > e.zOrder)
			|| (following != null && following.zOrder < e.zOrder)) )
			sorted = false;

		if( index > orderStart && index < orderEnd && order[index - 1] < 0 ) index--;
		if( index == orderEnd ) {
			orderEnd++;
		} else if( index == orderStart && orderStart > 0 ) {
			index = --orderStart;
		} else if( order[index] >= 0 ) {
			if( index == orderStart ) {
				var extra = hxd.Math.imax(16, count >> 1);
				var i = orderEnd;
				while( i > orderStart ) {
					--i;
					var slot = order[i];
					order[i + extra] = slot;
					if( slot >= 0 ) elements[slot].orderIndex = i + extra;
				}

				orderEnd += extra;
				orderStart += extra;
				index = --orderStart;
			} else {
				var i = orderEnd++;
				while( i > index ) {
					var slot = order[i - 1];
					order[i] = slot;
					if( slot >= 0 ) elements[slot].orderIndex = i;
					--i;
				}
			}
		}

		if( index != orderEnd - 1 || index != e.slot ) linearOrder = false;
		order[index] = e.slot;
		e.orderIndex = index;
		count++;
		needsGeometry = true;
		selectionValid = false;
	}

	/** Resolves a handle issued by this batch, or returns null after removal. */
	public function resolve(handle:SpriteHandle):BatchElement {
		return handle != null && handle.owner == this && generations[handle.slot] == handle.generation
			? elements[handle.slot] : null;
	}

	/** Removes all elements and invalidates their handles. */
	public function clear() {
		for( i in orderStart...orderEnd ) {
			var slot = order[i];
			if( slot >= 0 ) release(elements[slot]);
		}

		resumeUpdate = null;
		orderStart = orderEnd = count = 0;
		sorted = true;
		linearOrder = true;
		blockBounds.resize(0);
		preferCompaction = false;
		state.clear();
		state.disposeIndexed();
		needsGeometry = true;
		selectionValid = false;
		primaryId = 0;
	}

	/** Creates and adds an element with the given tile. */
	public function alloc(t:Tile):BatchElement {
		return add(new BatchElement(t));
	}

	/** Inserts an element immediately before an existing element. */
	public function insertBefore(e:BatchElement, before:BatchElement) {
		if( e == before && e.batch == this ) return e;
		if( count != 0 && (before == null || before.batch != this) ) throw "Invalid insertion anchor";

		detach(e);
		attach(e, count == 0 ? orderEnd : before.orderIndex);
		return e;
	}

	/** Inserts an element immediately after an existing element. */
	public function insertAfter(e:BatchElement, after:BatchElement) {
		if( e == after && e.batch == this ) return e;
		if( count != 0 && (after == null || after.batch != this) ) throw "Invalid insertion anchor";

		detach(e);
		attach(e, count == 0 ? orderEnd : after.orderIndex + 1);
		return e;
	}

	function release(e:BatchElement) {
		var slot = e.slot;
		if( slot < textureIds.length ) setSlotTexture(slot, null, false);
		elements[slot] = null;
		e.batch = null;
		e.slot = -1;
		if( generations[slot] < 0x7FFFFFFF ) {
			generations[slot]++;
			freeSlots.push(slot);
		}
	}

	function removeOrder(e:BatchElement) {
		order[e.orderIndex] = -1;
		needsGeometry = true;
		selectionValid = false;
		if( --count == 0 ) {
			orderStart = orderEnd = 0;
			sorted = true;
		} else {
			while( order[orderStart] < 0 ) orderStart++;
			while( order[orderEnd - 1] < 0 ) orderEnd--;
			if( orderEnd - orderStart > count * 2 || orderStart > hxd.Math.imax(64, count) ) compactOrder();
		}
	}

	function compactOrder() {
		linearOrder = false;
		var dst = 0;
		for( i in orderStart...orderEnd ) {
			var slot = order[i];
			if( slot < 0 ) continue;
			order[dst] = slot;
			elements[slot].orderIndex = dst++;
		}

		orderStart = 0;
		orderEnd = dst;
	}

	function delete(e:BatchElement) {
		if( e == updating || e == resumeUpdate ) resumeUpdate = elementAt(e.orderIndex + 1, 1);
		removeOrder(e);
		release(e);
	}

	function reorder(e:BatchElement) {
		removeOrder(e);
		insertOrder(e, findZOrder(e.zOrder));
	}

	function elementAt(index:Int, step:Int):BatchElement {
		while( index >= orderStart && index < orderEnd ) {
			var slot = order[index];
			if( slot >= 0 ) return elements[slot];
			index += step;
		}
		return null;
	}

	override function sync(ctx) {
		super.sync(ctx);
		if( hasUpdate ) {
			invalidateSync();
			var e = elementAt(orderStart, 1);
			while( e != null ) {
				updating = e;
				resumeUpdate = null;
				if( !e.update(ctx.elapsedTime) ) e.remove();
				e = e.batch == this ? elementAt(e.orderIndex + 1, 1) : resumeUpdate;
			}
			updating = resumeUpdate = null;
		}
	}

	function set_hasUpdate(value:Bool) {
		if( value ) invalidateSync();
		return hasUpdate = value;
	}


	override function getBoundsRec( relativeTo, out, forSize ) {
		super.getBoundsRec(relativeTo, out, forSize);
		for( e in getElements() ) {
			var t = e.t;
			if( hasRotationScale ) {
				var ca = Math.cos(e.rotation), sa = Math.sin(e.rotation);
				var hx = t.width, hy = t.height;
				var px = t.dx * e.scaleX, py = t.dy * e.scaleY;
				var x, y;

				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = (t.dx + hx) * e.scaleX, py = t.dy * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = t.dx * e.scaleX, py = (t.dy + hy) * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = (t.dx + hx) * e.scaleX, py = (t.dy + hy) * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);
			} else
				addBounds(relativeTo, out, e.x + t.dx, e.y + t.dy, t.width, t.height);
		}
	}

	inline function markDirty(slot:Int, flags = ALL_DIRTY) {
		needsGeometry = true;
		if( (flags & TILE_DIRTY) != 0 ) selectionValid = false;
		if( recordMode != 0 ) {
			var previous = dirtySlots[slot];
			if( previous == 0 ) dirty.push(slot);
			dirtySlots[slot] = previous | flags;
		}
	}

	function prepareStorage(mode:Int, frame:Int) {
		var stride = QuadInstances.format(mode).stride;
		var needed = elements.length;
		if( needed > slotsPrepared || mode != recordMode ) {
			if( needed > slotsPrepared ) slotsPrepared = hxd.Math.imax(needed, hxd.Math.imax(16, slotsPrepared << 1));
			records.grow(slotsPrepared * stride);
			if( textureIds.length < slotsPrepared ) textureIds[slotsPrepared - 1] = 0;
			bounds[((slotsPrepared + BLOCK_MASK) & ~BLOCK_MASK) * 4 - 1] = 0.;
		}

		var changed = dirty.length != 0 || mode != recordMode;
		if( storageChangeFrame != frame ) {
			storageChangeFrame = frame;
			storageChangedSlots = 0;
		}
		if( mode != recordMode ) {
			storageChangedSlots = needed;
			selectionValid = false;
			residentAllDirty = true;
			blockBounds.resize(0);
			recordMode = mode;
			for( slot in 0...needed ) prepareSlot(slot, stride, mode);
		} else {
			if( tileRevision != Tile.spriteRevision ) {
				for( slot in 0...needed ) {
					var e = elements[slot];
					if( e == null || !e.visible || e.t.spriteStamp <= tileRevision ) continue;
					markDirty(slot, ALL_DIRTY);
					changed = true;
				}
			}

			storageChangedSlots += dirty.length;
			for( slot in dirty ) prepareSlot(slot, stride, mode, dirtySlots[slot]);
		}

		tileRevision = Tile.spriteRevision;
		dirty.resize(0);
		return changed;
	}

	function prepareSlot(slot:Int, stride:Int, mode:Int, flags = ALL_DIRTY) {
		dirtySlots[slot] = 0;
		var e = elements[slot];
		if( e == null || !e.visible ) {
			setSlotTexture(slot, null, false);
			return;
		}

		var t = e.t;
		state.invalidateIndexedSlot(slot, t.getTexture() != null);
		if( resident != null && !residentAllDirty ) {
			residentDirty.push(slot);
			if( residentDirty.length >= ((elements.length + 3) >> 2) ) {
				residentAllDirty = true;
				residentDirty.resize(0);
			}
		}

		if( flags == COLOR_DIRTY ) {
			var color = slot * stride + 8;
			records[color] = e.r;
			records[color + 1] = e.g;
			records[color + 2] = e.b;
			records[color + 3] = e.a;
			return;
		}

		if( (flags & TILE_DIRTY) != 0 ) {
			if( t.spriteStamp < 0 ) t.spriteStamp = 0;
			setSlotTexture(slot, t.getTexture(), true);
		}

		var x:Float, y:Float, dx:Float, dy:Float, crossX:Float, crossY:Float;
		var left:Float, right:Float, top:Float, bottom:Float;
		if( mode == QuadInstances.AFFINE ) {
			var ca = Math.cos(e.rotation), sa = Math.sin(e.rotation);
			var x0 = t.dx * e.scaleX, x1 = (t.dx + t.width) * e.scaleX;
			var y0 = t.dy * e.scaleY, y1 = (t.dy + t.height) * e.scaleY;
			x = x0 * ca - y0 * sa + e.x;
			y = y0 * ca + x0 * sa + e.y;
			dx = (x1 - x0) * ca;
			dy = (y1 - y0) * ca;
			crossX = (y0 - y1) * sa;
			crossY = (x1 - x0) * sa;
			left = e.x + Math.min(x0 * ca, x1 * ca) + Math.min(-y0 * sa, -y1 * sa);
			right = e.x + Math.max(x0 * ca, x1 * ca) + Math.max(-y0 * sa, -y1 * sa);
			top = e.y + Math.min(x0 * sa, x1 * sa) + Math.min(y0 * ca, y1 * ca);
			bottom = e.y + Math.max(x0 * sa, x1 * sa) + Math.max(y0 * ca, y1 * ca);
		} else {
			x = e.x + t.dx;
			y = e.y + t.dy;
			var x1 = x + t.width + 0.1;
			var y1 = y + t.height + 0.1;
			dx = x1 - x;
			dy = y1 - y;
			crossX = crossY = 0.;
			left = Math.min(x, x1);
			right = Math.max(x, x1);
			top = Math.min(y, y1);
			bottom = Math.max(y, y1);
		}

		var b = ((slot & ~BLOCK_MASK) << 2) + (slot & BLOCK_MASK);
		bounds[b] = left;
		bounds[b + BLOCK_SIZE] = right;
		bounds[b + 2 * BLOCK_SIZE] = top;
		bounds[b + 3 * BLOCK_SIZE] = bottom;
		if( selectionValid && selectionCulled && (selectionSize != visibleCount ||
			right < selectionBounds.xMin || left > selectionBounds.xMax ||
			bottom < selectionBounds.yMin || top > selectionBounds.yMax) )
			selectionValid = false;

		// maintain conservative block bounds when individual sprites move
		if( linearOrder ) {
			var block = (slot >> BLOCK_SHIFT) << 2;
			while( block >= blockBounds.length ) {
				blockBounds.push(Math.POSITIVE_INFINITY);
				blockBounds.push(Math.NEGATIVE_INFINITY);
				blockBounds.push(Math.POSITIVE_INFINITY);
				blockBounds.push(Math.NEGATIVE_INFINITY);
			}
			blockBounds[block] = Math.isNaN(left) ? Math.NEGATIVE_INFINITY : Math.min(blockBounds[block], left);
			blockBounds[block + 1] = Math.isNaN(right) ? Math.POSITIVE_INFINITY : Math.max(blockBounds[block + 1], right);
			blockBounds[block + 2] = Math.isNaN(top) ? Math.NEGATIVE_INFINITY : Math.min(blockBounds[block + 2], top);
			blockBounds[block + 3] = Math.isNaN(bottom) ? Math.POSITIVE_INFINITY : Math.max(blockBounds[block + 3], bottom);
		}

		QuadInstances.write(records, slot * stride, mode, t, x, y, dx, dy, crossX, crossY, e.r, e.g, e.b, e.a, flags == TRANSFORM_DIRTY);
	}

	inline function setSlotTexture(slot:Int, texture:h3d.mat.Texture, visible:Bool) {
		var previous = textureIds[slot];
		var id = !visible ? 0 : texture == null ? -1 : texture.id;
		if( previous != id ) {
			textureIds[slot] = id;
			if( previous == -1 ) missingTextures--;
			if( id == -1 ) missingTextures++;
			if( previous != 0 ) {
				visibleCount--;
				if( previous == primaryId ) primaryCount--;
			}
			if( visibleCount == 0 ) primaryId = id;
			if( id != 0 ) {
				visibleCount++;
				if( id == primaryId && id > 0 ) primaryCount++;
			}
		}
	}

	/** Replaces element positions from two arrays in rendering order. */
	public function setPositions(x:Array<Float>, y:Array<Float>) {
		if( x.length != count || y.length != count ) throw "Position arrays must match the sprite count";

		var j = 0;
		for( i in orderStart...orderEnd ) {
			var slot = order[i];
			if( slot < 0 ) continue;
			var e = elements[slot];
			e.x = x[j];
			e.y = y[j++];
		}
	}

	function select(viewport:h2d.col.Bounds):Int {
		if( selectionValid && selectionCulled == (viewport != null) &&
			(viewport == null || (selectionBounds.xMin == viewport.xMin && selectionBounds.xMax == viewport.xMax &&
				selectionBounds.yMin == viewport.yMin && selectionBounds.yMax == viewport.yMax)) )
			return selectionSize;

		selectionCulled = viewport != null;
		if( viewport != null ) selectionBounds.load(viewport);

		state.clear();
		var useBlocks = linearOrder && orderEnd - orderStart == count && ((orderEnd + BLOCK_MASK) >> BLOCK_SHIFT) <= (blockBounds.length >> 2);
		#if (hl && bael && nipa_native_sprite_jobs)
		if( count >= 128 && primaryCount == visibleCount && primaryCount > 0 ) {
			if( selected.length < visibleCount ) selected[visibleCount - 1] = 0;
			var size = NativeJobs.selectSpriteInstances(hl.Bytes.getArray(order), orderStart, orderEnd,
				hl.Bytes.getArray(textureIds), hl.Bytes.getArray(bounds), hl.Bytes.getArray(selected),
				useBlocks ? hl.Bytes.getArray(blockBounds) : null,
				viewport == null ? Math.NEGATIVE_INFINITY : viewport.xMin,
				viewport == null ? Math.POSITIVE_INFINITY : viewport.xMax,
				viewport == null ? Math.NEGATIVE_INFINITY : viewport.yMin,
				viewport == null ? Math.POSITIVE_INFINITY : viewport.yMax);
			if( size >= 0 ) {
				if( size > 0 ) state.setTexture(elements[selected[0]].t.getTexture());
				state.add(size * 4);
				return finishSelection(size);
			}
		}
		#end

		var size = 0;
		var runStart = 0;
		var activeSlot = -1;
		var activeId = 0;
		var runId = 0;
		// a missing texture inherits the preceding binding even when its sprite is culled
		final independent = missingTextures == 0;
		final directSlots = useBlocks && visibleCount == count && independent;
		var blockEnd = orderStart;
		var inside = false;
		var i = orderStart;
		while( i < orderEnd ) {
			if( useBlocks && independent && viewport != null && i == blockEnd ) {
				var block = (i >> BLOCK_SHIFT) << 2;
				blockEnd = hxd.Math.imin(orderEnd, (i + BLOCK_SIZE) & ~BLOCK_MASK);
				var left = blockBounds[block], right = blockBounds[block + 1];
				var top = blockBounds[block + 2], bottom = blockBounds[block + 3];
				if( right < viewport.xMin || left > viewport.xMax || bottom < viewport.yMin || top > viewport.yMax ) {
					i = blockEnd;
					continue;
				}

				inside = left >= viewport.xMin && right <= viewport.xMax && top >= viewport.yMin && bottom <= viewport.yMax;
			}

			var slot = directSlots ? i : order[i];
			i++;
			if( !directSlots ) {
				if( slot < 0 ) continue;
				var id = textureIds[slot];
				if( id == 0 ) continue;
				if( id > 0 ) {
					activeId = id;
					activeSlot = slot;
				}
			}

			if( viewport != null && !inside ) {
				var b = ((slot & ~BLOCK_MASK) << 2) + (slot & BLOCK_MASK);
				if( bounds[b + BLOCK_SIZE] < viewport.xMin || bounds[b] > viewport.xMax ||
					bounds[b + 3 * BLOCK_SIZE] < viewport.yMin || bounds[b + 2 * BLOCK_SIZE] > viewport.yMax ) continue;
			}

			if( directSlots ) {
				activeId = textureIds[slot];
				activeSlot = slot;
			}

			if( activeId != runId ) {
				state.add((size - runStart) * 4);
				state.setTexture(elements[activeSlot].t.getTexture());
				runId = activeId;
				runStart = size;
			}
			selected[size++] = slot;
		}

		state.add((size - runStart) * 4);
		return finishSelection(size);
	}

	function finishSelection(size:Int):Int {
		selectionSize = size;
		selectionValid = true;
		instanceRunsReady = false;
		selectionDirect = size == count && linearOrder && orderStart == 0 && orderEnd == count;
		if( !selectionDirect && size > 0 && selected[0] == 0 && selected[size - 1] == size - 1 ) {
			var i = 1;
			while( i < size && selected[i] == i ) i++;
			selectionDirect = i == size;
		}

		return size;
	}

	function hasInstanceRuns(size:Int) {
		if( instanceRunsReady ) return instanceRuns.length != 0;
		instanceRunsReady = true;
		instanceRuns.resize(0);

		for( i in 1...size ) {
			if( selected[i] == selected[i - 1] + 1 ) continue;
			if( instanceRuns.length == MAX_INSTANCE_RUNS ) {
				instanceRuns.resize(0);
				return false;
			}
			instanceRuns.push(i);
		}

		if( instanceRuns.length == MAX_INSTANCE_RUNS || (instanceRuns.length >= 32 && size < (instanceRuns.length + 1) * 16) ) {
			instanceRuns.resize(0);
			return false;
		}

		instanceRuns.push(size);
		return true;
	}

	@:access(h2d.RenderContext)
	function canCompact(ctx:RenderContext) {
		return count >= 8192 && linearOrder && orderStart == 0 && orderEnd == count && visibleCount == count &&
			(primaryCount == count || ctx.canBatchTextures()) && h2d.impl.SpriteCompaction.supported(ctx.engine, count);
	}

	function uploadResident(mode:Int) {
		var format = QuadInstances.format(mode);
		var newBuffer = resident == null || resident.isDisposed() || resident.format != format || resident.vertices < elements.length;
		if( newBuffer ) {
			if( resident != null ) resident.dispose();
			resident = new h3d.Buffer(slotsPrepared, format, [Dynamic]);
			residentAllDirty = true;
		}

		var count = elements.length;
		var dirtyCount = residentDirty.length;
		var full = residentAllDirty;
		var uploaded = 0;
		if( !full && dirtyCount != 0 ) {
			// include short clean gaps to reduce the number of transfers
			residentDirty.sort((a, b) -> a - b);
			uploadRanges.resize(0);
			var start = residentDirty[0];
			var end = start + 1;
			for( i in 1...dirtyCount ) {
				var slot = residentDirty[i];
				if( slot - end > 8 ) {
					uploadRanges.push(start);
					uploadRanges.push(end);
					uploaded += end - start;
					if( uploadRanges.length == MAX_UPLOAD_RANGES * 2 ) {
						full = true;
						break;
					}
					start = slot;
				}
				end = slot + 1;
			}
			if( !full ) {
				uploadRanges.push(start);
				uploadRanges.push(end);
				uploaded += end - start;
				full = uploaded >= (count >> 1);
			}
		}

		if( full ) {
			#if (!macro && (gfx_opengl || (!gfx_vulkan && !gfx_dx11 && !gfx_dx12 && !gfx_metal)))
			var driver = h3d.Engine.getCurrent().driver;
			if( !newBuffer && Std.isOfType(driver, h3d.impl.driver.opengl.OpenGLDriver) ) driver.discardBuffer(resident);
			#end
			resident.uploadFloats(records, 0, count);
			#if nipa_measure_instance_uploads
			QuadInstances.uploadedBytes += count * format.strideBytes;
			#end
		} else if( dirtyCount != 0 ) {
			var handled = false;
			#if (hl && bael && gfx_vulkan)
			var vulkan = Std.downcast(h3d.Engine.getCurrent().driver, h3d.impl.driver.vulkan.VulkanDriver);
			if( vulkan != null && uploadRanges.length > 2 ) {
				vulkan.uploadQuadInstanceRanges(resident, records, uploadRanges);
				handled = true;
			}
			#end

			if( !handled ) {
				for( i in 0...(uploadRanges.length >> 1) ) {
					var start = uploadRanges[i << 1];
					var length = uploadRanges[(i << 1) + 1] - start;
					resident.uploadFloats(records, start * format.stride, length, start);
				}
			}
			#if nipa_measure_instance_uploads
			QuadInstances.uploadedBytes += uploaded * format.strideBytes;
			#end
		}

		residentAllDirty = false;
		residentDirty.resize(0);
	}

	function packInstances(size:Int, mode:Int, instanceData:hxd.FloatBuffer):hxd.FloatBuffer {
		var stride = QuadInstances.format(mode).stride;
		var length = size * stride;
		if( selectionDirect ) return records;

		if( instanceData.length < length ) instanceData.grow(hxd.Math.imax(length, instanceData.length << 1));
		#if hl
		var dst = hl.Bytes.getArray(instanceData.getNative());
		var src = hl.Bytes.getArray(records.getNative());
		#if (bael && nipa_native_sprite_jobs)
		if( size >= 128 && NativeJobs.packSpriteInstances(src, records.length, hl.Bytes.getArray(selected), size, dst, stride) )
			return instanceData;
		#end
		#end

		for( i in 0...size ) {
			var from = selected[i] * stride;
			var to = i * stride;
			#if hl
			for( j in 0...stride ) dst.setF32((to + j) << 2, src.getF32((from + j) << 2));
			#else
			for( j in 0...stride ) instanceData[to + j] = records[from + j];
			#end
		}
		return instanceData;
	}

	function flushGeometry(size:Int) {
		if( tmpBuf == null ) tmpBuf = new hxd.FloatBuffer();
		var length = size * 32;
		if( tmpBuf.length < length ) tmpBuf.grow(hxd.Math.imax(length, tmpBuf.length << 1));
		#if hl
		var data = hl.Bytes.getArray(tmpBuf.getNative());
		#end
		var pos = 0;
		for( i in 0...size ) {
			var e = elements[selected[i]];
			var t = e.t;
			var r:hxd.impl.Float32 = e.r, g:hxd.impl.Float32 = e.g, b:hxd.impl.Float32 = e.b, a:hxd.impl.Float32 = e.a;
			inline function emit(x:Float, y:Float, u:hxd.impl.Float32, v:hxd.impl.Float32) {
				#if hl
				var offset = pos << 2;
				data.setF32(offset, x);
				data.setF32(offset + 4, y);
				data.setF32(offset + 8, u);
				data.setF32(offset + 12, v);
				data.setF32(offset + 16, r);
				data.setF32(offset + 20, g);
				data.setF32(offset + 24, b);
				data.setF32(offset + 28, a);
				pos += 8;
				#else
				tmpBuf[pos++] = x;
				tmpBuf[pos++] = y;
				tmpBuf[pos++] = u;
				tmpBuf[pos++] = v;
				tmpBuf[pos++] = r;
				tmpBuf[pos++] = g;
				tmpBuf[pos++] = b;
				tmpBuf[pos++] = a;
				#end
			}

			if( hasRotationScale ) {
				var ca = Math.cos(e.rotation), sa = Math.sin(e.rotation);
				var x0 = t.dx * e.scaleX, x1 = (t.dx + t.width) * e.scaleX;
				var y0 = t.dy * e.scaleY, y1 = (t.dy + t.height) * e.scaleY;
				emit(x0 * ca - y0 * sa + e.x, y0 * ca + x0 * sa + e.y, t.u0, t.v0);
				emit(x1 * ca - y0 * sa + e.x, y0 * ca + x1 * sa + e.y, t.u1, t.v1);
				emit(x0 * ca - y1 * sa + e.x, y1 * ca + x0 * sa + e.y, t.u2c, t.v2c);
				emit(x1 * ca - y1 * sa + e.x, y1 * ca + x1 * sa + e.y, t.u3, t.v3);
			} else {
				var x0 = e.x + t.dx, y0 = e.y + t.dy;
				var x1 = x0 + t.width + 0.1, y1 = y0 + t.height + 0.1;
				emit(x0, y0, t.u0, t.v0);
				emit(x1, y0, t.u1, t.v1);
				emit(x0, y1, t.u2c, t.v2c);
				emit(x1, y1, t.u3, t.v3);
			}
		}

		var bufferVertices = size * 4;
		if( buffer != null && !buffer.isDisposed() ) {
			if( buffer.vertices >= bufferVertices ) {
				buffer.uploadFloats(tmpBuf, 0, bufferVertices);
				return;
			}
			buffer.dispose();
		}

		buffer = hxd.impl.Allocator.get().ofSubFloats(tmpBuf, bufferVertices, hxd.BufferFormat.H2D, Dynamic);
		bufferLoads += 1;
	}

	override function draw( ctx : RenderContext ) {
		drawWith(ctx, this);
	}

	@:allow(h2d)
	function drawWith( ctx:RenderContext, obj : Drawable ) {
		if( count == 0 ) return;

		var cull = obj == this && shaders == null && ctx.getCullingViewport(obj, drawViewport);
		if( cull && drawViewport.isEmpty() ) return;

		var mode = 0;
		if( count >= QuadInstances.MIN_BATCH_SIZE && ctx.supportsInstances(obj) && ctx.onBeginDraw == null )
			mode = hasRotationScale ? QuadInstances.AFFINE : QuadInstances.COMPACT;

		if( mode != 0 ) ctx.flush();

		var storageMode = hasRotationScale ? QuadInstances.AFFINE : QuadInstances.COMPACT;
		var changed = false;
		if( dirty.length != 0 || recordMode != storageMode || tileRevision != Tile.spriteRevision ) {
			changed = prepareStorage(storageMode, ctx.frame);
		}

		if( mode != 0 ) {
			// compact on the CPU when updating the source would cost more than uploading the selection
			var heavyChurn = storageChangeFrame == ctx.frame && storageChangedSlots >= (count >> 2);
			if( cull && preferCompaction && !heavyChurn && (changed || !selectionCulled || selectionBounds.xMin != drawViewport.xMin ||
				selectionBounds.xMax != drawViewport.xMax || selectionBounds.yMin != drawViewport.yMin ||
				selectionBounds.yMax != drawViewport.yMax) && canCompact(ctx) ) {
				if( compaction == null ) compaction = new h2d.impl.SpriteCompaction();
				compaction.viewport.load(drawViewport);
				needsGeometry = true;

				if( primaryCount == count ) {
					uploadResident(mode);
					if( compaction.dispatch(ctx, resident, count) ) {
						if( ctx.prepareBatch(obj, mode) ) {
							ctx.swapTexture(elements[0].t.getTexture());
							compaction.draw(ctx.engine, @:privateAccess ctx.quadInstances, mode);
						}
						return;
					}
				} else {
					// keep the complete texture table resident while cameras move
					select(null);
					if( state.drawTexturedInstances(ctx, obj, mode, records, null, 0, count, elements, compaction) != 0 )
						return;
				}
			}

			var size = select(cull ? drawViewport : null);
			preferCompaction = cull && size >= 4096 && size >= (count >> 2) && !selectionDirect &&
				canCompact(ctx) && !hasInstanceRuns(size);
			needsGeometry = true;
			if( size == 0 ) return;

			if( ctx.canBatchTextures() &&
				state.drawTexturedInstances(ctx, obj, mode, records, selectionDirect ? null : selected, 0, size, elements) != 0 )
				return;

			if( !ctx.prepareBatch(obj, mode) ) return;

			var stream = @:privateAccess ctx.quadInstances;
			var sparseChurn = size < (elements.length >> 1) && storageChangeFrame == ctx.frame && storageChangedSlots * 2 >= size &&
				(resident == null || residentAllDirty || residentDirty.length != 0);
			if( !sparseChurn && (selectionDirect || hasInstanceRuns(size)) ) {
				uploadResident(mode);
				stream.bind(resident);
				if( selectionDirect ) state.drawInstances(ctx, stream, mode);
				else state.drawInstanceRuns(ctx, stream, mode, selected, instanceRuns);
			} else {
				var instanceData = packInstances(size, mode, @:privateAccess ctx.instanceScratch);
				state.drawInstances(ctx, stream, mode, instanceData);
			}
			return;
		}

		if( cull || changed || needsGeometry || !fullGeometry || (buffer != null && buffer.isDisposed()) ) {
			var size = select(cull ? drawViewport : null);
			empty = size == 0;
			if( !empty ) flushGeometry(size);
			fullGeometry = !cull;
			needsGeometry = false;
		}

		if( empty || buffer == null || !ctx.beginDrawBatchState(obj) ) return;
		state.drawQuads(ctx, buffer);
	}

	/**
		Checks if SpriteBatch contains any elements.
	**/
	public inline function isEmpty() {
		return count == 0;
	}

	/**
		Returns an Iterator of all SpriteBatch elements.

		Adding or removing the elements will affect the Iterator results.
	**/
	public inline function getElements() {
		return new ElementsIterator(this, 1);
	}

	/**
		Iterates through the elements in reverse from the end to the beginning.

		Adding or removing the elements will affect the Iterator results.
	**/
	public inline function getElementsReversed() {
		return new ElementsIterator(this, -1);
	}

	/**
		Get number of elements in SpriteBatch
		@return Int
	**/
	function get_length():Int {
		return count;
	}

	override function onRemove() {
		state.disposeIndexed();
		compaction?.dispose();
		compaction = null;
		preferCompaction = false;
		super.onRemove();
		if( resident != null ) {
			resident.dispose();
			resident = null;
		}
		residentDirty.resize(0);
		if( buffer != null ) {
			buffer.dispose();
			buffer = null;
		}
		state.clear();
		needsGeometry = true;
		selectionValid = false;
	}
}
