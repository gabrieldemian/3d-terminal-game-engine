const std = @import("std");

const utils = @import("utils.zig");
const Vec3 = utils.Vec3;
const Vec4 = utils.Vec4;
const Mat3 = utils.Mat3;
const Mat4 = utils.Mat4;

pub const Quat = struct {
    // (xi, yj, zk, w)
    v: Vec4,

    /// Return a quaternion from its unit vector part where
    /// `v = (x*s, y*s, z*s, cos(a / 2))`.
    pub fn init(v: Vec4) Quat {
        return .{ .v = v };
    }

    /// Return a quaternion given a normalized `u` orientation,
    /// in the euler axis (x, y, z) and angle `a` in radians.
    pub fn from_unit_and_angle(comptime u: Vec3, a: f32) Quat {
        @setFloatMode(.optimized);
        const half = a * 0.5;
        const s = @sin(half);
        const c = @cos(half);
        return init(.{ u[0] * s, u[1] * s, u[2] * s, c });
    }

    /// Rotate a point `p` by the given unit quaternion `q`.
    pub inline fn rotate(self: Quat, p: Vec4) Vec4 {
        @setFloatMode(.optimized);
        const cqp = utils.cross(self.v, p);
        const dot: f32 = @reduce(.Add, self.v * p);
        const s: Vec4 = @splat(2.0 * self.v[3] * self.v[3] - 1.0);
        const w2vec: Vec4 = @splat(2 * self.v[3]);
        return p * s + w2vec * cqp + @as(Vec4, @splat(2.0 * dot)) * self.v;
    }

    pub fn mat3(self: Quat) Mat3 {
        const x, const y, const z, const w = self.v;
        const s = 2.0 * self.v[3] * self.v[3] - 1.0;
        const xy = x * y;
        const xz = x * z;
        const yz = y * z;
        const xw = x * w;
        const yw = y * w;
        const zw = z * w;
        return .{
            // zig fmt: off
            .{ s + 2 * x * x   , 2 * (xy - zw), 2 * (xz + yw) },
            .{ 2 * (xy + zw), s + 2 * y * y   , 2 * (yz - xw) },
            .{ 2 * (xz - yw), 2 * (yz + xw), s + 2 * z * z    },
        };
    }

    pub fn mat4(self: Quat) Mat4 {
        const m = self.mat3();
        return .{
            .{ m[0][0], m[0][1], m[0][2], 0 },
            .{ m[1][0], m[1][1], m[1][2], 0 },
            .{ m[2][0], m[2][1], m[2][2], 0 },
            .{ 0,       0,       0,       1 },
            // zig fmt: on
        };
    }

    pub fn merge(q1: Quat, q2: Quat) Quat {
        @setFloatMode(.optimized);
        const x1, const y1, const z1, const w1 = q1.v;
        const x2, const y2, const z2, const w2 = q2.v;
        return Quat.init(Vec4{
            w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
            w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
            w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
            w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2,
        });
    }

    pub fn merge2(q1: Quat, q2: Quat) Quat {
        @setFloatMode(.optimized);
        return Quat.init(q1.v * q2.v);
    }
};

test "bench_quat" {
    const p = Vec4{ 0, 1, 0, 0 };
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const a = std.math.degreesToRadians(45);
    const q = Quat.from_unit_and_angle(.{ 1, 0, 0 }, a);
    const m = q.mat4();
    const res = utils.mul_mat4(p, &m);
    std.debug.print("a: {d}\n", .{a});
    std.debug.print("p: {any}\n", .{p});
    std.debug.print("q: {any}\n", .{q});
    std.debug.print("r: {any}\n", .{res});

    const now = clock.now(io);
    for (0..1_000_000) |_| {
        // const r = q.rotate(p);
        const r = utils.mul_mat4(p, &m);
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // 9ms
}

test "bench_merge" {
    const clock = std.Io.Clock.boot;
    const io = @constCast(&std.Io.Threaded.init(std.testing.allocator, .{})).io();
    const a = std.math.degreesToRadians(45);

    const now = clock.now(io);
    for (0..1_000_000) |_| {
        const r = Quat.from_unit_and_angle(
            .{ 1, 0, 0 },
            a,
        ).merge2(Quat.from_unit_and_angle(
            .{ 0, 1, 0 },
            a,
        ));
        std.mem.doNotOptimizeAway(r);
    }
    const took = now.untilNow(io, clock);
    std.debug.print("took: {d}ms\n", .{took.toMilliseconds()});
    // 9ms
}
