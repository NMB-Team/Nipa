package hxsl;

import hxsl.Ast;
using hxsl.Ast;

/**
	Emits WGSL from Nipa's already linked, flattened HXSL stages.
	The packed globals and params retain the same vec4 layout as the runtime.
**/
class WgslOut {
	public var bindings(default, null):Array<{variable:TVar, binding:Int, slot:Int}> = [];
	public var locations(default, null):Map<String,Int>;

	var names:Map<Int,String> = [];
	var privateVars:Map<Int,TVar> = [];
	var access:Map<Int,String> = [];
	var helpers:Array<String> = [];
	var builtins:Map<TGlobal,Bool> = [];
	var nextHelper = 0;
	var vertex:Bool;
	var compute:Bool;
	var workgroup = [1,1,1];
	var group:Int;
	var depthSlots:Array<Bool>;
	var depthNames:Map<String,Bool> = [];

	public function new(group:Int, ?locations:Map<String,Int>, ?depthSlots:Array<Bool>) {
		this.group = group;
		this.depthSlots = depthSlots == null ? [] : depthSlots;
		this.locations = locations == null ? [] : locations;
	}

	function name(v:TVar):String {
		var n = names.get(v.id);
		if(n == null) {
			n = "v" + v.id + "_" + ~/[^a-zA-Z0-9_]/g.replace(v.name, "_");
			names.set(v.id,n);
		}

		return n;
	}

	function ty(t:Type):String {
		return switch(t) {
			case TInt | TEnum(_): "i32";
			case TBool: "bool";
			case TFloat: "f32";
			case TVec(n,k): 'vec$n<' + (switch(k) {case VFloat:"f32"; case VInt:"i32"; case VBool:"bool";}) + ">";
			case TBytes(4): "vec4<u32>";
			case TMat2: "mat2x2f";
			case TMat3: "mat3x3f";
			case TMat4: "mat4x4f";
			case TMat3x4: "mat3x4f";
			case TSampler(dim,arr): "texture_" + (switch(dim) {case T1D:"1d";case T2D:"2d";case T3D:"3d";case TCube:"cube";}) + (arr ? "_array" : "") + "<f32>";
			case TBuffer(t,SConst(0),_): 'array<${ty(t)}>';
			case TArray(t,SConst(n)) | TBuffer(t,SConst(n),_): 'array<${ty(t)},$n>';
			default: throw "WGSL: unsupported type " + t;
		};
	}

	function read(v:TVar):String {
		var a = access.get(v.id);

		return a == null ? name(v) : a;
	}

	function helper(t:Type, body:String):String {
		var n = "_value" + nextHelper++;
		helpers.push('fn $n() -> ${ty(t)} {\n$body\n}');

		return n + "()";
	}

	function value(e:TExpr):String {
		return switch(e.e) {
			case TBlock(el):
				var s = [for(i in 0...el.length-1) stmt(el[i])].join("\n");
				helper(e.t, s + "\nreturn " + value(el[el.length-1]) + ";");
			case TIf(c,a,b) if(b != null):
				// use a helper because select evaluates both branches
				helper(e.t, 'if (${value(c)}) { return ${value(a)}; } else { return ${value(b)}; }');
			default: expr(e);
		};
	}

	function swizzle(regs:Array<Component>):String {
		return [for(r in regs) "xyzw".charAt(r.getIndex())].join("");
	}

	function global(g:TGlobal):String {
		return switch(g) {
			case ToInt: "i32";
			case ToFloat: "f32";
			case ToUInt: "u32";
			case ToBool: "bool";
			case IVec2: "vec2i";
			case IVec3: "vec3i";
			case IVec4: "vec4i";
			case BVec2: "vec2<bool>";
			case BVec3: "vec3<bool>";
			case BVec4: "vec4<bool>";
			case Mat2:"mat2x2f";
			case Mat3:"mat3x3f";
			case Mat4:"mat4x4f";
			case Mat3x4:"mat3x4f";
			case LReflect:"reflect";
			case Inversesqrt:"inverseSqrt";
			case DFdx:"dpdx";
			case DFdy:"dpdy";
			case RoundEven:"round";
			case UnpackSnorm4x8:"unpack4x8snorm";
			case UnpackUnorm4x8:"unpack4x8unorm";
			case BitCount:"countOneBits";
			case FindLSB:"firstTrailingBit";
			case FindMSB:"firstLeadingBit";
			case FragCoord:"_fragCoord";
			case FrontFacing:"_frontFacing";
			case FragDepth:"_out.depth";
			case VertexID:"_vertexID";
			case InstanceID:"_instanceID";
			case ComputeVar_GlobalInvocation:"_globalInvocation";
			case ComputeVar_LocalInvocation:"_localInvocation";
			case ComputeVar_WorkGroup:"_workGroup";
			case ComputeVar_LocalInvocationIndex:"_localInvocationIndex";
			case GroupMemoryBarrier:"workgroupBarrier";
			default:
				var n = g.getName();
				n.charAt(0).toLowerCase() + n.substr(1);
		};
	}

	function texName(e:TExpr):String {
		return switch(e.e) {
			case TArray({e:TVar(v)}, {e:TConst(CInt(i))}): name(v) + "_" + i;
			case TVar(v): name(v);
			default: throw "WGSL: dynamic sampler selection is not supported";
		};
	}

	function call(g:TGlobal,args:Array<TExpr>, result:Type):String {
		var a = [for(x in args) value(x)];
		switch(g) {
			case Texture | TextureLod | TextureGrad | Texel | TexelLod | TextureSize:
				var tex = texName(args[0]);
				var depth = depthNames.exists(tex);
				var isArray = args[0].t.match(TSampler(_,true));
				if(g == TextureSize) {
					var base = 'textureDimensions($tex' + (a.length > 1 ? ', i32(${a[1]})' : '') + ')';

					return '${ty(result)}($base)';
				}

				var coord = a[1];
				var coordArgs = isArray ? '($coord).xy, i32(round(($coord).z))' : coord;
				if(g == Texel || g == TexelLod)
					{ var load = 'textureLoad($tex, ' + (isArray ? 'vec2i(($coord).xy), i32(($coord).z)' : 'vec2i($coord)') + ', ' + (a.length > 2 ? 'i32(${a[2]})' : '0') + ')'; return depth ? 'vec4f($load)' : load; }
				var sampled = switch(g) {
					case Texture if(vertex || compute): 'textureSampleLevel($tex, ${tex}_sampler, $coordArgs, ${depth ? "0" : "0.0"})';
					case Texture: 'textureSample($tex, ${tex}_sampler, $coordArgs)';
					case TextureLod: 'textureSampleLevel($tex, ${tex}_sampler, $coordArgs, ${depth ? "i32("+a[2]+")" : a[2]})';
					case TextureGrad: 'textureSampleGrad($tex, ${tex}_sampler, $coordArgs, ${a[2]}, ${a[3]})';
					default: throw "WGSL: invalid texture operation";
				};

				return depth ? 'vec4f($sampled)' : sampled;
			case ScreenToUv:
				return '(${a[0]} * vec2f(0.5,-0.5) + vec2f(0.5))';
			case UvToScreen:
				return '(${a[0]} * vec2f(2.0,-2.0) + vec2f(-1.0,1.0))';
			case Saturate:
				return 'clamp(${a[0]}, ${ty(result)}(0.0), ${ty(result)}(1.0))';
			case Mod:
				return '(${a[0]} - ${a[1]} * floor(${a[0]} / ${a[1]}))';
			case InvLerp:
				return 'clamp((${a[0]} - ${a[1]}) / (${a[2]} - ${a[1]}), 0.0, 1.0)';
			case Mat3 if(args.length == 1 && args[0].t.match(TMat4|TMat3x4)):
				return 'mat3x3f(${a[0]}[0].xyz,${a[0]}[1].xyz,${a[0]}[2].xyz)';
			case Mat3x4 if(args.length == 1 && args[0].t == TMat4):
				return 'mat3x4f(${a[0]}[0],${a[0]}[1],${a[0]}[2])';
			case FloatBitsToInt | FloatBitsToUint | IntBitsToFloat | UintBitsToFloat:
				return 'bitcast<${ty(result)}>(${a[0]})';
			case VertexID | InstanceID | FragCoord | FragDepth | FrontFacing | ComputeVar_GlobalInvocation | ComputeVar_LocalInvocation | ComputeVar_LocalInvocationIndex | ComputeVar_WorkGroup:
				return global(g);
			default: return global(g) + "(" + a.join(", ") + ")";
		}
	}

	function expr(e:TExpr):String {
		return switch(e.e) {
			case TConst(CInt(n)): Std.string(n);
			case TConst(CFloat(f)):
				var s = Std.string(f);
				if(!Math.isFinite(f)) throw "WGSL: non-finite floating point constant";
				s.indexOf(".") < 0 && s.indexOf("e") < 0 ? s + ".0" : s;
			case TConst(CBool(b)): Std.string(b);
			case TVar(v): read(v);
			case TGlobal(g): global(g);
			case TParenthesis(x): "(" + value(x) + ")";
			case TBinop(OpMult,a,b) if(a.t.match(TVec(3,_)) && b.t == TMat3x4):
				'(vec4f(${value(a)},1.0) * ${value(b)})';
			case TBinop(op,a,b):
				'(${value(a)} ${Printer.opStr(op)} ${value(b)})';
			case TUnop(op,a):
				(switch(op) {case OpNot:"!"; case OpNeg:"-"; case OpNegBits:"~"; default:throw "WGSL: unsupported unary expression " + op;}) + "(" + value(a) + ")";
			case TSwiz(x,regs):
				if(x.t == TFloat) regs.length == 1 ? value(x) : 'vec${regs.length}f(${value(x)})'
				else '(${value(x)}).${swizzle(regs)}';
			case TCall({e:TGlobal(g)},args): call(g,args,e.t);
			case TArray(x,i) if(e.t.match(TSampler(_,_))): texName(e);
			case TArray(x,i): '${value(x)}[${value(i)}]';
			case TArrayDecl(el): ty(e.t) + "(" + [for(x in el) value(x)].join(",") + ")";
			case TField(x,f): '${value(x)}.$f';
			case TMeta(_,_,x): value(x);
			default: throw "WGSL: unsupported expression " + e.e;
		};
	}

	function stmt(e:TExpr):String {
		return switch(e.e) {
			case TBlock(el): "{\n" + [for(x in el) stmt(x)].join("\n") + "\n}";
			case TVarDecl(v,init):
				privateVars.set(v.id,v);
				init == null ? "" : '${name(v)} = ${value(init)};';
			case TBinop(op = OpAssign|OpAssignOp(_),{e:TSwiz(x,regs)},b) if(regs.length > 1):
				// evaluate the rhs exactly once before changing any component
				var n = "_rhs" + nextHelper++;
				var target = lvalue(x);
				var opString = Printer.opStr(op);
				var s = 'let $n = ${value(b)};\n';
				for(i in 0...regs.length)
					s += '$target.${"xyzw".charAt(regs[i].getIndex())} $opString $n.${"xyzw".charAt(i)};\n';
				"{\n" + s + "}";
			case TBinop(op = OpAssign|OpAssignOp(_),a,b):
				// WGSL requires unwrapped assignment targets
				'${lvalue(a)} ${Printer.opStr(op)} ${value(b)};';
			case TIf(c,a,b): 'if (${value(c)}) ${block(a)}' + (b == null ? "" : ' else ${block(b)}');
			case TFor(v,{e:TBinop(OpInterval,a,b)},loop):
				privateVars.set(v.id,v);

				var n = name(v);
				'for ($n = ${value(a)}; $n < ${value(b)}; $n++) ${block(loop)}';
			case TWhile(c,b,true): 'while (${value(c)}) ${block(b)}';
			case TWhile(c,b,false): 'loop { ${stmt(b)} continuing { break if !(${value(c)}); } }';
			case TSwitch(x,cases,def):
				'switch (${value(x)}) { ' + [for(c in cases) 'case ' + [for(v in c.values) value(v)].join(",") + ": " + block(c.expr)].join("\n") + ' default: ' + (def == null ? "{}" : block(def)) + " }";
			case TCall({e:TGlobal(SetLayout)},_): "";
			case TReturn(x): x == null ? (compute ? "return;" : "return _out;") : 'return ${value(x)};';
			case TDiscard: "discard;";
			case TBreak: "break;";
			case TContinue: "continue;";
			case TMeta(_,_,x): stmt(x);
			case TSyntax(target,code,args) if(target == "wgsl"):
				~/\$([0-9]+)/g.map(code, r -> value(args[Std.parseInt(r.matched(1))].e)) + ";";
			case TSyntax(_,_,_): throw "WGSL: shader contains target-specific source";
			default: value(e) + ";";
		};
	}

	function lvalue(e:TExpr):String {
		return switch(e.e) {
			case TSwiz(x,regs): '${lvalue(x)}.${swizzle(regs)}';
			case TArray(x,i): '${lvalue(x)}[${value(i)}]';
			case TField(x,f): '${lvalue(x)}.$f';
			case TVar(v): read(v);
			case TGlobal(g): global(g);
			default: throw "WGSL: invalid assignment target";
		};
	}

	function block(e:TExpr):String return e.e.match(TBlock(_)) ? stmt(e) : "{\n" + stmt(e) + "\n}";

	function collect(e:TExpr):Void {
		switch(e.e) {
			case TGlobal(g): builtins.set(g,true);
			case TCall({e:TGlobal(SetLayout)},args):
				for(i=>a in args) switch(a.e) {case TConst(CInt(n)):workgroup[i]=n;default:throw "WGSL: workgroup sizes must be constants";}
			default:
		}

		e.iter(collect);
	}

	public function run(s:ShaderData):String {
		if(s.funs.length != 1 || !s.funs[0].kind.match(Vertex|Fragment|Main)) throw "WGSL: expected a flattened shader stage";
		vertex = s.funs[0].kind == Vertex;
		compute = s.funs[0].kind == Main;
		collect(s.funs[0].expr);

		var input = [];
		var output = [];
		var globals = [];
		var loc = 0;
		var outLoc = 0;
		var binding = 0;
		var texSlot = 0;
		for(v in s.vars) {
			final n = name(v);
			switch(v.kind) {
				case Input:
					input.push('@location(${loc++}) $n: ${ty(v.type)},');
					access.set(v.id,"_in." + n);
				case Var:
					var l = locations.get(v.name);
					if(l == null) {
						l = locations.keys().hasNext() ? Lambda.count(locations) : 0;
						locations.set(v.name,l);
					}

					var field = '@location($l) ' + (v.type.match(TInt|TVec(_,VInt)) || Tools.hasQualifier(v,Flat) ? "@interpolate(flat) " : "") + '$n: ${ty(v.type)},';
					(vertex ? output : input).push(field);
					access.set(v.id,(vertex ? "_out." : "_in.") + n);
				case Output:
					output.push((vertex ? "@builtin(position)" : '@location(${outLoc++})') + ' $n: ${ty(v.type)},');
					access.set(v.id,"_out." + n);
				case Param | Global:
					switch(v.type) {
						case TArray(t,SConst(count)) if(t.match(TSampler(_,_))):
							for(i in 0...count) {
								bindings.push({variable:v,binding:binding,slot:i});

								var texType = ty(t);
								var texName = '${n}_$i';
								if(depthSlots[texSlot++] == true) {
									depthNames.set(texName,true);
									texType = switch(t) {
										case TSampler(T2D,false):"texture_depth_2d";
										case TSampler(T2D,true):"texture_depth_2d_array";
										case TSampler(TCube,false):"texture_depth_cube";
										default:throw "WGSL: unsupported depth texture dimension";
									};
								}

								globals.push('@group($group) @binding(${binding++}) var $texName: $texType;');
								globals.push('@group($group) @binding(${binding++}) var ${n}_${i}_sampler: sampler;');
							}
						case TBuffer(t,_,k):
							bindings.push({variable:v,binding:binding,slot:0});

							var storage = k == Uniform ? "uniform" : k == RW ? "storage, read_write" : "storage, read";
							globals.push('@group($group) @binding(${binding++}) var<$storage> $n: ${ty(v.type)};');
						default:
							bindings.push({variable:v,binding:binding,slot:0});
							globals.push('@group($group) @binding(${binding++}) var<uniform> $n: ${ty(v.type)};');
					}
				case Local: privateVars.set(v.id,v);
				case Function:
			}
		}

		var prologue = [];
		for(g in [VertexID,InstanceID,FragCoord,FrontFacing,ComputeVar_GlobalInvocation,ComputeVar_LocalInvocation,ComputeVar_LocalInvocationIndex,ComputeVar_WorkGroup]) if(builtins.exists(g)) {
			var builtin = switch(g) {case VertexID:"vertex_index";case InstanceID:"instance_index";case FragCoord:"position";case FrontFacing:"front_facing";case ComputeVar_GlobalInvocation:"global_invocation_id";case ComputeVar_LocalInvocation:"local_invocation_id";case ComputeVar_LocalInvocationIndex:"local_invocation_index";case ComputeVar_WorkGroup:"workgroup_id";default:"";};
			var t = switch(g) {case FragCoord:"vec4f";case FrontFacing:"bool";case ComputeVar_GlobalInvocation|ComputeVar_LocalInvocation|ComputeVar_WorkGroup:"vec3u";default:"u32";};
			var converted = t == "u32" ? "i32" : t == "vec3u" ? "vec3i" : t;
			input.push('@builtin($builtin) builtin_$builtin: $t,');
			globals.push('var<private> ${global(g)}: $converted;');

			var v = '_in.builtin_$builtin';
			prologue.push('${global(g)} = ' + (t != converted ? '$converted($v)' : v) + ";");
		}

		if(builtins.exists(FragDepth)) output.push("@builtin(frag_depth) depth: f32,");

		var body = stmt(s.funs[0].expr);
		var result = new StringBuf();
		if(input.length > 0) result.add("struct StageInput {\n" + input.join("\n") + "\n}\nvar<private> _in: StageInput;\n");
		if(!compute) result.add("struct StageOutput {\n" + output.join("\n") + "\n}\nvar<private> _out: StageOutput;\n");
		for(v in privateVars) result.add('var<${compute && Tools.hasQualifier(v,Shared) ? "workgroup" : "private"}> ${name(v)}: ${ty(v.type)};\n');
		for(g in globals) result.add(g + "\n");
		for(h in helpers) result.add(h + "\n");
		result.add((compute ? "@compute @workgroup_size("+workgroup.join(",")+")" : vertex ? "@vertex" : "@fragment") + " fn main(" + (input.length > 0 ? "stageInput: StageInput" : "") + ")" + (compute ? "" : " -> StageOutput") + " {\n");
		if(input.length > 0) result.add("_in = stageInput;\n");
		result.add(prologue.join("\n") + "\n" + body + (compute ? "\n}" : "\nreturn _out;\n}"));

		return result.toString();
	}
}
