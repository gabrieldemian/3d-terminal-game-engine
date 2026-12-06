const std = @import("std");
const math = std.math;
const expect = std.testing.expect;

const term = @import("term.zig");

pub const Vec2 = @Vector(2, f32);
pub const Vec3 = @Vector(3, f32);
pub const Vec4 = @Vector(4, f32);
pub const Vec9 = @Vector(9, f32);
pub const Vec12 = @Vector(12, f32);
pub const Mat4 = [4]Vec4;

const light = norm(Vec3{ 0, 0, -0.0001 });
const light2 = norm(Vec4{ 0, 0, -0.0001, 0 });
const camera = Vec4{ 0, 0, 0, 0 };

/// Backface culling.
/// Returns true if the triangle should be culled.
pub inline fn backface_cull(v0: Vec4, v1: Vec4, v2: Vec4) bool {
    return dot(cross2(v1 - v0, v2 - v0), camera - v0) < 0;
}

/// Backface culling in NDC space.
/// Return true if should be culled.
/// usually slower then culling in world space.
pub inline fn backface_cull_ndc(v0: Vec3, v1: Vec3, v2: Vec3) bool {
    return (v1[0] - v0[0]) * (v2[1] - v0[1]) - (v1[1] - v0[1]) * (v2[0] - v0[0]) <= 0;
}

/// Return the normal of a triangle (a ray that points outwards).
pub inline fn normal(v0: Vec3, v1: Vec3, v2: Vec3) Vec3 {
    return norm(cross2(v1 - v0, v2 - v0));
}

/// Cast a ray between point `p` and triangle `v` and return the dot product.
pub inline fn normdot(p: Vec3, v0: Vec3, v1: Vec3, v2: Vec3) f32 {
    return dot(normal(v0, v1, v2), norm(p - v0));
}

/// Return luminescence of triangle between 0.2..1.0
pub inline fn lumi(v0: anytype, v1: anytype, v2: anytype) @TypeOf(v0) {
    return @splat(math.clamp(normdot(light, v0, v1, v2), 0.2, 1.0));
}

const inv_centroid = Vec4{ 1, 1, 1, 1 } / Vec4{ 3, 3, 3, 3 };

/// Return luminescence of triangle between 0.2..0.9.
/// As if a light were pointing from the camera towards -Z.
pub inline fn lumi2(v0: Vec4, v1: Vec4, v2: Vec4) Vec3 {
    const r: Vec4 = @splat(math.clamp(
        dot(norm((v0 + v1 + v2) * inv_centroid), light2),
        0.2,
        0.9,
    ));
    return .{ r[0], r[1], r[2] };
}

/// From NDC (-1 to 1) space to screen space/view space.
pub inline fn screen_space(ndc: Vec4) Vec4 {
    return ndc * term.halfcolsrows;
}

const fovy = math.pi / 4.0;
const fovy_tan = @tan(fovy);
const near = 0.1;
const far = 300;
pub const top = near * fovy_tan;
pub var projection_matrix: Mat4 = undefined;

pub inline fn proj_mat(r: f32) Mat4 {
    return .{
        .{ near / r, 0, 0, 0 },
        .{ 0, near / top, 0, 0 },
        .{ 0, 0, (far + near) / (near - far), (2 * far * near) / (near - far) },
        .{ 0, 0, -1, 0 },
    };
}

/// Project from world space to clip space.
/// OpenGL symmetric matrix.
/// After perspective divide NDC: lr [-1 1] bt [-1 1] nf [0 1]
pub inline fn project(v: Vec4) Vec4 {
    // deg = rad * 180 / PI
    // math.pi / 2 = 180/2 = 90°
    return mul_mat4(v, &projection_matrix);
}

pub inline fn project2(v: Vec4, m: *const Mat4) Vec4 {
    return mul_mat4(v, m);
}

var clipbuf: [24]Vec4 = undefined;

const Plane = struct { axis: u2, sign: f32 };

// near, left, right, bottom, top — near first so w > 0 afterwards.
const planes = [_]Plane{
    // zig fmt: off
    .{ .axis = 2, .sign = 1.0 },  // near   z >= -w
    .{ .axis = 0, .sign = 1.0 },  // left   x >= -w
    .{ .axis = 0, .sign = -1.0 }, // right  x <=  w
    .{ .axis = 1, .sign = 1.0 },  // bottom y >= -w
    .{ .axis = 1, .sign = -1.0 }, // top    y <=  w
    // .{ .axis = 2, .sign = -1.0 }, // far    z <=  w
    // zig fmt: on
};

/// Returns the vertex count for `dst`.
fn clip_plane(src: []const Vec4, dst: []Vec4, pl: Plane) usize {
    if (src.len == 0) return 0;

    var vert_count: usize = 0;
    var prev = src[src.len - 1];
    const prev_arr: [4]f32 = prev;
    var dprev = pl.sign * prev_arr[pl.axis] + prev_arr[3];

    for (src) |curr| {
        const curr_arr: [4]f32 = curr;
        const dcurr = pl.sign * curr_arr[pl.axis] + curr_arr[3];
        const pin = dprev >= 0;
        const cin = dcurr >= 0;
        const t: Vec4 = @splat(dprev / (dprev - dcurr));

        if (pin and cin) {
            dst[vert_count] = curr;
            vert_count += 1;
        } else if (pin and !cin) {
            dst[vert_count] = prev + t * (curr - prev);
            vert_count += 1;
        } else if (!pin and cin) {
            dst[vert_count] = prev + t * (curr - prev);
            vert_count += 1;
            dst[vert_count] = curr;
            vert_count += 1;
        }
        prev = curr;
        dprev = dcurr;
    }
    return vert_count;
}

var clip_a: [12]Vec4 = undefined;

// Clip a triangle in clip space to NDC [-1 1] and Z [0 1].
// Where the last value is `1/w`.
pub fn clip(c0: Vec4, c1: Vec4, c2: Vec4) []Vec4 {
    if (inside_frustum(c0, c1, c2)) {
        clipbuf[0..3].* = .{ to_ndc(c0), to_ndc(c1), to_ndc(c2) };
        return clipbuf[0..3];
    }
    clip_a[0] = c0;
    clip_a[1] = c1;
    clip_a[2] = c2;
    var b: [12]Vec4 = undefined;
    var len: usize = 3;
    var src: []Vec4 = &clip_a;
    var dst: []Vec4 = &b;

    for (planes) |pl| {
        len = clip_plane(src[0..len], dst, pl);
        if (len == 0) return &.{};
        const t = src;
        src = dst;
        dst = t;
    }

    var ndc: [12]Vec4 = undefined;
    for (0..len) |i| {
        ndc[i] = to_ndc(src[i]);
    }

    // fan triangulate
    const tris = len - 2;
    for (0..tris) |i| {
        clipbuf[3 * i + 0] = ndc[0];
        clipbuf[3 * i + 1] = ndc[i + 1];
        clipbuf[3 * i + 2] = ndc[i + 2];
    }
    return clipbuf[0 .. tris * 3];
}

/// If a point is fully inside the plane.
inline fn inside(pl: Plane, v: Vec4) bool {
    return pl.sign * v[pl.axis] + v[3] >= 0;
}

/// Cheaper to check if the entire triangle is inside the frustum
/// before clipping, which is the case most of the times.
inline fn inside_frustum(c0: Vec4, c1: Vec4, c2: Vec4) bool {
    inline for (planes) |pl| {
        if (!inside(pl, c0) or !inside(pl, c1) or !inside(pl, c2)) return false;
    }
    return true;
}

pub inline fn outside_frustum(c0: Vec4, c1: Vec4, c2: Vec4) bool {
    inline for (planes) |pl| {
        if (!inside(pl, c0) and !inside(pl, c1) and !inside(pl, c2)) return true;
    }
    return false;
}

pub fn to_ndc(v: Vec4) Vec4 {
    const iw = 1 / v[3];
    return .{
        v[0] * iw,
        v[1] * iw,
        v[2] * iw,
        v[3],
    };
}

pub fn move_z(v: Vec3, d: f32) Vec3 {
    return .{ v[0], v[1], v[2] + d };
}

pub fn yaw(v: Vec4, a: f32) Vec4 {
    const sin = @sin(a);
    const cos = @cos(a);
    return .{ v[0] * cos + v[2] * sin, v[1], -v[0] * sin + v[2] * cos, v[3] };
}

/// Around Z
pub inline fn yaw_mat4(s: f32, c: f32) Mat4 {
    // zig fmt: off
    return .{
        .{ c, -s, 0, 0 },
        .{ s,  c, 0, 0 },
        .{ 0,  0, 1, 0 },
        .{ 0,  0, 0, 1 },
    };
}

/// Around Y
pub inline fn pitch_mat4(s: f32, c: f32) Mat4 {
    // zig fmt: off
    return .{
        .{  c, 0, s, 0 },
        .{  0, 1, 0, 0 },
        .{ -s, 0, c, 0 },
        .{  0, 0, 0, 1 },
    };
}

/// Around X
pub inline fn roll_mat4(s: f32, c: f32) Mat4 {
    // zig fmt: off
    return .{
        .{ 1, 0,  0, 0 },
        .{ 0, c, -s, 0 },
        .{ 0, s,  c, 0 },
        .{ 0, 0,  0, 1 },
    };
    // zig fmt: on
}

pub inline fn mul_mat4(v: Vec4, m: *const Mat4) Vec4 {
    @setFloatMode(.optimized);
    // x0 y0 z0 w0
    // x1 y1 z1 w1
    // x2 y2 z2 w2
    // x3 y3 z3 w3
    // result
    // x = x0 + y0 + z0 + w0
    return .{
        @reduce(.Add, v * m[0]),
        @reduce(.Add, v * m[1]),
        @reduce(.Add, v * m[2]),
        // TODO: we never use the v[3] and it's replaced soon
        // v[3],
        @reduce(.Add, v * m[3]),
    };
}

/// Combine 2 4x4 matrices.
pub inline fn merge_mat4(a: Mat4, b: Mat4) Mat4 {
    @setFloatMode(.optimized);
    var r: Mat4 = undefined;
    inline for (0..4) |i| {
        const a0: Vec4 = @splat(a[i][0]);
        const a1: Vec4 = @splat(a[i][1]);
        const a2: Vec4 = @splat(a[i][2]);
        const a3: Vec4 = @splat(a[i][3]);
        r[i] = a0 * b[0] + a1 * b[1] + a2 * b[2] + a3 * b[3];
    }
    return r;
}

/// Normalize vector `v`
pub inline fn norm(v: anytype) @TypeOf(v) {
    return v / @as(@TypeOf(v), @splat(magnitude(v)));
}

/// |v|
pub inline fn magnitude(v: anytype) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

/// a × b
pub inline fn cross(a: Vec4, b: Vec4) Vec4 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0,
    };
}

pub inline fn cross2(a: Vec4, b: Vec4) Vec4 {
    const mask = @Vector(4, i32){ 1, 2, 0, 3 };
    const a_yzx = @shuffle(f32, a, undefined, mask);
    const b_yzx = @shuffle(f32, b, undefined, mask);
    const c = a * b_yzx - a_yzx * b;
    return @shuffle(f32, c, undefined, mask);
}

/// a · b
pub inline fn dot(a: anytype, b: anytype) f32 {
    return @reduce(.Add, a * b);
}

/// Return a positive number if `p` is on the left side of `a` and `b`
pub inline fn edge_cross(a: anytype, b: anytype, p: anytype) f32 {
    const ab = Vec2{ b[0], b[1] } - Vec2{ a[0], a[1] };
    const ap = Vec2{ p[0], p[1] } - Vec2{ a[0], a[1] };
    return ab[0] * ap[1] - ab[1] * ap[0];
}

/// Barycentric coordinates
pub fn bary(v0: anytype, v1: anytype, v2: anytype, p: Vec2) Vec3 {
    const inv_area: Vec3 = @splat(1 / edge_cross(v0, v1, v2));
    const alpha = edge_cross(v1, v2, p);
    const beta = edge_cross(v2, v0, p);
    const gamma = edge_cross(v0, v1, p);
    return Vec3{ alpha, beta, gamma } * inv_area;
}

test "bench_cross" {
    const v0 = Vec4{ 0.3, 0.3, 0.3, 1 };
    const v1 = Vec4{ 0.7, 1.8, 2.1, 1 };
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const now = clock.now(io);

    for (0..100_000_0) |_| {
        const r = cross2(v0, v1);
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // took: 17ms
    // took: 10ms
}

test "bench_project" {
    const m = proj_mat(10);
    const v0 = Vec4{ 0.3, 0.3, 0.3, 1 };
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const now = clock.now(io);

    for (0..100_000_0) |_| {
        const r = project2(v0, &m);
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // took: 20ms
    // took: 18ms
}

test "bench_mat" {
    const s = @sin(Vec2{ 0.3, 0.3 });
    const c = @cos(Vec2{ 0.3, 0.3 });
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const a = roll_mat4(s[0], c[0]);
    const b = pitch_mat4(s[1], c[1]);
    const now = clock.now(io);

    for (0..100_000) |_| {
        const r = merge_mat4(a, b);
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // i-j-k took: 25ms
    // simd took:  9ms
}

test "bench_vec" {
    const s = @sin(Vec2{ 0.3, 0.3 });
    const c = @cos(Vec2{ 0.3, 0.3 });
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const m = roll_mat4(s[0], c[0]);
    const v = Vec4{ 2, 3, 4, 1 };
    const now = clock.now(io);

    for (0..100_000) |_| {
        const r = mul_mat4(v, m);
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // 1st version: 6ms
    // 2nd version 2ms
}

test "cull" {
    // front triangle
    const a = move_z(Vec3{ 1, 1, 1 }, -3.5);
    const b = move_z(Vec3{ -1, 1, 1 }, -3.5);
    const c = move_z(Vec3{ -1, -1, 1 }, -3.5);
    try expect(!backface_cull(a, b, c));
}

test "cull_2" {
    // back triangle
    const a = Vec3{ -3, 3, -3 };
    const b = Vec3{ 3, 3, -3 };
    const c = Vec3{ 3, -3, -3 };
    try expect(backface_cull(a, b, c));

    // rotated back triangle -> front triangle
    //
    // either put them on the origin or just do a half
    // rotation and move towards the camera.
    //
    // const center = (a + b + c) / @as(Vec3, @splat(3));
    const move_to_camera = Vec3{ 1, 1, -3 };
    try expect(!backface_cull(
        yaw(a, math.pi) * move_to_camera,
        yaw(b, math.pi) * move_to_camera,
        yaw(c, math.pi) * move_to_camera,
    ));
}

test "cross" {
    const a = Vec3{ 2, 3, 4 };
    const b = Vec3{ 5, 6, 7 };
    const c = cross(a, b);
    try expect(c[0] == -3);
    try expect(c[1] == 6);
    try expect(c[2] == -3);
}

test "normalize" {
    const v = Vec3{ 10, 10, 10 };
    const n = norm(v);
    // a normalized vector has a length of ~1
    const sum = @reduce(.Add, n * n);
    try expect(sum > 0.999999 and sum < 1.000001);
    try expect(n[0] == 0.57735026);
    try expect(n[1] == 0.57735026);
    try expect(n[2] == 0.57735026);
}

test "magnitude" {
    const v = Vec3{ 10, 10, 10 };
    const vlen = magnitude(v);
    try expect(vlen == 17.320509);
}

test "dot_product" {
    const a = Vec2{ -12, 16 };
    const b = Vec2{ 12, 9 };
    const d = dot(a, b);
    try expect(d == 0);
}

test "dot_product_1" {
    const a = Vec3{ 0, 0, -1 };
    const b = Vec3{ 0, 0, -1 };
    const d = dot(a, b);
    // same direction
    try expect(d == 1);
}

test "dot_product_2" {
    const a = Vec3{ 0, 0, -1 };
    const b = Vec3{ 0, 0, 1 };
    const d = dot(a, b);
    // pointing to each other (opposite directions)
    try expect(d == -1);
}

// hide cursor \x1b[?25l
// show l -> h

// clear screen and put cursor at top left
// "\x1b[2J\x1b[H"

// writes hello at the same position if called in a loop
// \x1b[Hhello

// true color
//
// background = 19 bytes + text bytes
// \x1b[48;2;025;010;200mTRUECOLOR
//
// foreground
// \x1b[38;2;25;10;200mTRUECOLOR
//
// ";2" means
// 2 = direct color / RGB
// 5 = indexed palette index 0..255 color
// 3 = CMY
// 4 = CMYK
//
// ";38" means
//
// cool pattern \/
// @round(
//     math.lerp(RED, GREEN, alpha) +
//     math.lerp(GREEN, BLUE, beta) +
//     math.lerp(BLUE, RED, gamma)
// );
