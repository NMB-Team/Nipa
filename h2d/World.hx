package h2d;

import h2d.col.Bounds;
import haxe.ds.IntMap;

@:noCompletion
@:allow(h2d.World)
class WorldEntry extends Bounds {
	var object : Object;
	var order : Int;
	var queued = false;
	var unbounded = true;
	var level = -1;
	var cell : WorldCell;
	var slot : Int;

	function new(object, order) {
		super();
		this.object = object;
		this.order = order;
	}
}

private class WorldCell {
	public var x : Int;
	public var y : Int;
	public var entries : Array<WorldEntry> = [];

	public function new(x, y) {
		this.x = x;
		this.y = y;
	}
}

private class WorldGrid {
	public var rows : IntMap<IntMap<WorldCell>> = new IntMap();
	public var cellCount = 0;
	public var size : Float;

	public function new(size) {
		this.size = size;
	}
}

/**
	A spatially indexed container. Each immediate child's subtree is indexed in
	world-local coordinates and rendered in ordinary scene graph order.

	Plain containers, allocated Bitmaps and TileGroups provide automatic bounds.
	Custom objects can provide conservative local bounds with
	`Object.setCullingBounds`. Children with unknown or shader-displaced bounds
	are always considered. Simulation and input keep their usual scene behavior.
**/
class World extends Object {
	final grids : Array<WorldGrid> = [];
	final always = new WorldCell(0, 0);
	final pending : Array<WorldEntry> = [];
	final visibleEntries : Array<WorldEntry> = [];
	final viewport = new Bounds();
	final extent = new Bounds();
	final queryEntries : Array<WorldEntry> = [];
	final orderedEntries : Array<WorldEntry> = [];
	final selectedWords : Array<Int> = [];
	var nextOrder = 0;
	var orderDirty = false;

	public function new(?parent : Object, cellSize = 256.) {
		super();

		if( !Math.isFinite(cellSize) || cellSize <= 0 || !Math.isFinite(cellSize * 2097152) )
			throw "Invalid World cell size";

		for( i in 0...8 ) {
			grids.push(new WorldGrid(cellSize));
			cellSize *= 8;
		}

		if( parent != null ) parent.addChild(this);
	}

	@:allow(h2d.Object)
	function register(child:Object) {
		if( children[children.length - 1] != child || nextOrder == 0x7FFFFFFF )
			orderDirty = true;

		var entry = new WorldEntry(child, nextOrder);
		if( !orderDirty ) {
			orderedEntries.push(entry);
			nextOrder++;
		}
		child.worldEntry = entry;
		queue(entry);
	}

	override function removeChild(child:Object) {
		if( child.parent != this ) return;

		var entry = child.worldEntry;
		if( entry != null ) {
			child.worldEntry = null;
			if( !orderDirty ) orderedEntries[entry.order] = null;
			if( nextOrder > children.length * 2. + 4096 ) orderDirty = true;

			unlink(entry);
			entry.object = null;
		}

		super.removeChild(child);
	}

	function queue(entry:WorldEntry) {
		if( entry.queued ) return;
		entry.queued = true;
		pending.push(entry);
	}

	function unlink(entry:WorldEntry) {
		var cell = entry.cell;
		if( cell == null ) return;

		var last = cell.entries.pop();
		if( last != entry ) {
			cell.entries[entry.slot] = last;
			last.slot = entry.slot;
		}
		entry.cell = null;

		if( entry.level >= 0 && cell.entries.length == 0 ) {
			var grid = grids[entry.level];
			var row = grid.rows.get(cell.y);
			row.remove(cell.x);
			if( !row.iterator().hasNext() ) grid.rows.remove(cell.y);
			grid.cellCount--;
		}
	}

	// wrap cell keys while retaining full-precision bounds for intersection tests
	static inline function key(cell:Float):Int {
		return Std.int(cell % 1073741824.) & 0x3FFFFFFF;
	}

	function refresh() {
		if( orderDirty ) {
			orderedEntries.resize(0);
			nextOrder = 0;
			for( child in children ) {
				var entry = child.worldEntry;
				entry.order = nextOrder++;
				orderedEntries.push(entry);
			}
			orderDirty = false;
		}

		for( entry in pending ) {
			entry.queued = false;
			var child = entry.object;
			if( child == null ) continue;

			var bounds : Bounds = entry;
			bounds.empty();
			entry.unbounded = child.visible && !child.addCullingBounds(bounds);
			if( !entry.unbounded && bounds.isEmpty() ) {
				unlink(entry);
				continue;
			}

			var level = -1;
			var cx = 0, cy = 0;
			if( !entry.unbounded ) {
				extent.addBounds(bounds);
				var width = bounds.width, height = bounds.height;
				for( i in 0...grids.length ) {
					var size = grids[i].size;
					if( width > size || height > size ) continue;

					var x = (bounds.xMin + width * 0.5) / size;
					var y = (bounds.yMin + height * 0.5) / size;
					if( Math.abs(x) >= 4503599627370496. || Math.abs(y) >= 4503599627370496. )
						continue;

					level = i;
					cx = key(Math.ffloor(x));
					cy = key(Math.ffloor(y));
					break;
				}
			}

			var cell = entry.cell;
			if( cell != null && entry.level == level && cell.x == cx && cell.y == cy )
				continue;

			unlink(entry);
			cell = always;
			if( level >= 0 ) {
				var grid = grids[level];
				var row = grid.rows.get(cy);
				if( row == null ) {
					row = new IntMap();
					grid.rows.set(cy, row);
				}

				cell = row.get(cx);
				if( cell == null ) {
					cell = new WorldCell(cx, cy);
					row.set(cx, cell);
					grid.cellCount++;
				}
			}

			entry.level = level;
			entry.cell = cell;
			entry.slot = cell.entries.length;
			cell.entries.push(entry);
		}
		pending.resize(0);
	}

	static inline function compare(a:WorldEntry, b:WorldEntry) {
		return a.order - b.order;
	}

	inline function collectCell(cell:WorldCell, area:Bounds, out:Array<WorldEntry>) {
		for( entry in cell.entries )
			if( entry.unbounded || area.intersects(entry) ) out.push(entry);
	}

	function collect(area:Bounds, out:Array<WorldEntry>) {
		if( area.xMin > area.xMax || area.yMin > area.yMax ) return;

		collectCell(always, area, out);
		for( grid in grids ) {
			if( grid.cellCount == 0 ) continue;

			var size = grid.size;
			// a cell stores centers, with up to half a cell of extent on each side
			var x0 = Math.ffloor(area.xMin / size - 0.5);
			var y0 = Math.ffloor(area.yMin / size - 0.5);
			var x1 = Math.ffloor(area.xMax / size + 0.5);
			var y1 = Math.ffloor(area.yMax / size + 0.5);
			var width = x1 - x0 + 1, height = y1 - y0 + 1;

			if( Math.abs(x0) >= 4503599627370496. || Math.abs(y0) >= 4503599627370496.
				|| width >= 1073741824. || height >= 1073741824.
				|| !(width * height < grid.cellCount) ) {
				for( row in grid.rows )
					for( cell in row ) collectCell(cell, area, out);
				continue;
			}

			for( dy in 0...Std.int(height) ) {
				var row = grid.rows.get(key(y0 + dy));
				if( row == null ) continue;

				for( dx in 0...Std.int(width) ) {
					var cell = row.get(key(x0 + dx));
					if( cell != null ) collectCell(cell, area, out);
				}
			}
		}

		if( out.length <= 1 ) return;
		var words = (nextOrder + 31) >>> 5;
		if( out.length < 512 || out.length < (words >> 2) ) {
			out.sort(compare);
			return;
		}

		// dense selections are cheaper to restore in scene order with a bitset
		for( i in selectedWords.length...words ) selectedWords.push(0);
		for( entry in out ) {
			var order = entry.order;
			selectedWords[order >>> 5] |= 1 << (order & 31);
		}

		var cursor = 0;
		for( i in 0...words ) {
			var bits = selectedWords[i];
			if( bits == 0 ) continue;

			selectedWords[i] = 0;
			var order = i << 5;
			do {
				if( (bits & 1) != 0 ) out[cursor++] = orderedEntries[order];
				order++;
				bits >>>= 1;
			} while( bits != 0 );
		}
	}

	/**
		Returns visible immediate children whose subtree bounds intersect `area`
		in world-local coordinates. Unknown bounds are included conservatively.
		Pass a reusable output array to avoid allocating the result array.
	**/
	public function query(area:Bounds, ?out:Array<Object>):Array<Object> {
		refresh();
		collect(area, queryEntries);

		if( out == null ) out = [];
		else out.resize(0);
		for( entry in queryEntries ) out.push(entry.object);
		queryEntries.resize(0);
		return out;
	}

	override function clone(?out:Object):Object {
		return super.clone(out == null ? new World(null, grids[0].size) : out);
	}

	override function drawContent(ctx:RenderContext) {
		if( !ctx.getCullingViewport(this, viewport) ) {
			super.drawContent(ctx);
			return;
		}

		refresh();
		if( viewport.xMin <= extent.xMin && viewport.xMax >= extent.xMax
			&& viewport.yMin <= extent.yMin && viewport.yMax >= extent.yMax ) {
			super.drawContent(ctx);
			return;
		}

		var overlapWidth = Math.min(viewport.xMax, extent.xMax) - Math.max(viewport.xMin, extent.xMin);
		var overlapHeight = Math.min(viewport.yMax, extent.yMax) - Math.max(viewport.yMin, extent.yMin);
		if( overlapWidth > 0 && overlapHeight > 0
			&& (overlapWidth / extent.width) * (overlapHeight / extent.height) >= 0.35 ) {
			if( ctx.front2back ) {
				var i = children.length;
				while( i-- > 0 ) {
					var entry = children[i].worldEntry;
					if( entry.unbounded || viewport.intersects(entry) ) entry.object.drawRec(ctx);
				}
				draw(ctx);
			} else {
				draw(ctx);
				for( child in children ) {
					var entry = child.worldEntry;
					if( entry.unbounded || viewport.intersects(entry) ) child.drawRec(ctx);
				}
			}
			return;
		}

		var count = visibleEntries.length;
		// one query buffer per nested draw of this world
		var entries = count == 0 ? visibleEntries : [];
		if( viewport.isEmpty() ) {
			for( entry in always.entries )
				if( entry.unbounded ) entries.push(entry);
			if( entries.length > 1 ) entries.sort(compare);
		} else {
			collect(viewport, entries);
		}

		if( ctx.front2back ) {
			var i = entries.length;
			while( i-- > 0 ) {
				var child = entries[i].object;
				if( child != null ) child.drawRec(ctx);
			}
			draw(ctx);
		} else {
			draw(ctx);
			for( entry in entries ) {
				var child = entry.object;
				if( child != null ) child.drawRec(ctx);
			}
		}

		entries.resize(0);
	}
}
