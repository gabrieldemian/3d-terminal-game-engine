const std = @import("std");
const Io = std.Io;

const colors = @import("colors.zig");
const key = @import("key.zig");
const mesh = @import("mesh.zig");
const Mesh = mesh.Mesh;
const quat = @import("quat.zig");
const Quat = quat.Quat;
const term = @import("term.zig");
const utils = @import("utils.zig");
const Vec2 = utils.Vec2;
const Vec3 = utils.Vec3;
const Vec4 = utils.Vec4;
const Mat4 = utils.Mat4;

const move_per_sec = 7.0;
const fps = 60;
const ms_to_sleep: i64 = @trunc((1000 / @as(f32, fps)));
const buf_extra = 3;

pub var should_quit = std.atomic.Value(bool).init(false);
pub var should_resize = std.atomic.Value(bool).init(false);
var stdinbuf: [64]u8 = undefined;
const is_benchmarking = false;

pub fn main(init: std.process.Init) !void {
    const arena_alloc = init.arena.allocator();

    term.handle_signals();
    const stdout = Io.File.stdout();
    const stdin = Io.File.stdin();
    term.resize(stdout);

    if (!is_benchmarking) try term.init(stdout, init.io);
    defer if (!is_benchmarking) term.deinit(stdout, init.io) catch {};

    if (!is_benchmarking) try term.raw_mode();
    defer if (!is_benchmarking) term.leave_raw_mode() catch {};

    var framebuf =
        try arena_alloc.alloc(u8, @as(usize, term.rows) * term.cols * term.cell_size + buf_extra);
    var cleared = try arena_alloc.alloc(u8, framebuf.len - buf_extra);

    framebuf[0..buf_extra].* = [buf_extra]u8{ 0x1b, '[', 'H' };
    var buf =
        framebuf[buf_extra..(@as(usize, term.cols) * term.rows * term.cell_size + buf_extra)];

    const clock = std.Io.Clock.boot;
    var last = clock.now(init.io);
    var frames: u64 = 0;
    var fps_ns: u32 = 0;

    var curr_keys_down: packed struct(u10) {
        w: bool,
        a: bool,
        s: bool,
        d: bool,
        h: bool,
        j: bool,
        k: bool,
        l: bool,
        @" ": bool,
        q: bool,
    } = @fromBackingInt(0);

    var zbuf = try arena_alloc.alloc(f32, @as(usize, term.cols) * term.rows);
    for (0..zbuf.len) |i| {
        term.put_clear_cell(cleared, i);
    }

    // globals from the camera
    var translate: Vec4 = @splat(0);
    // roll and pitch angles.
    var rotation: Vec2 = @splat(0);
    var last_fps: u64 = 0;

    var tiger = try mesh.MeshTexture.open(
        "tiger.obj",
        "tiger_uv.png",
        init.arena,
        init.io,
    );

    // tiger is too small in the obj file
    for (0..tiger.mesh.len) |i| {
        tiger.mesh[i] *= Vec4{ 5, 5, 5, 1 };
    }

    var meshes = [_]Mesh{
        try Mesh.open(
            "mountains.obj",
            init.arena,
            init.io,
        ),
        try mesh.MeshTexture.open(
            "squirrel.obj",
            "squirrel_uv.png",
            init.arena,
            init.io,
        ),
        tiger,
    };

    meshes[1].translate[2] += -3.5;
    meshes[2].translate[2] += -3.5;
    meshes[1].translate[0] += 3;
    meshes[2].translate[0] += 3;
    meshes[0].translate[1] = -10.0;
    meshes[1].translate[1] = 5.5;

    var out_len: usize = 0;
    for (meshes) |mesh_| {
        out_len += mesh_.mesh.len;
    }
    var vertex_buf = try arena_alloc.alloc(Vec4, out_len);
    var dirty = true;

    var s = @sin(rotation);
    var c = @cos(rotation);
    // var pitch_roll_mat = utils.merge_mat4(
    //     utils.roll_mat4(s[0], c[0]),
    //     utils.pitch_mat4(s[1], c[1]),
    // );
    var qmat = Quat.from_unit_and_angle(.{ 0, 1, 0 }, rotation[1]).mat4();

    while (!should_quit.load(.acquire)) {
        if (should_resize.swap(false, .seq_cst)) {
            term.resize(stdout);

            const new_len =
                (@as(usize, term.cols) * term.rows * term.cell_size) + buf_extra;

            framebuf = try arena_alloc.realloc(framebuf, new_len);
            framebuf[0..buf_extra].* = [buf_extra]u8{ 0x1b, '[', 'H' };
            buf = framebuf[buf_extra..new_len];

            zbuf = try arena_alloc.realloc(zbuf, @as(usize, term.cols) * term.rows);

            cleared = try arena_alloc.realloc(cleared, framebuf.len - buf_extra);
            for (0..zbuf.len) |i| {
                term.put_clear_cell(cleared, i);
            }
            dirty = true;
        }
        const fr_until_now = last.untilNow(init.io, clock);
        const dt_ns = last.untilNow(init.io, clock).toNanoseconds();
        // nanos to millis
        const dt = @as(f32, @floatFromInt(dt_ns)) / 1_000_000_000;
        const now = clock.now(init.io);
        last = now;

        if (!is_benchmarking) {
            const stdin_len = stdin.readStreaming(
                init.io,
                &[_][]u8{&stdinbuf},
            ) catch |e| switch (e) {
                else => 0,
            };
            if (stdin_len > 0) {
                var r = Io.Reader.fixed(stdinbuf[0..stdin_len]);
                // parse all key codes in stdin to see which keys are
                // pressed down and translate/transform all at once
                while (r.seek < r.end) {
                    if (key.parse(&r)) |k| {
                        const key_is_down = k.event != .release;
                        if (k.key == 'c' and k.mod.ctrl) should_quit.store(true, .release);
                        inline for (@typeInfo(@TypeOf(curr_keys_down)).@"struct".field_names) |n| {
                            if (k.key == n[0]) @field(curr_keys_down, n) = key_is_down;
                        }
                    } else {
                        break;
                    }
                }
            }
        }

        // --------------
        //     inputs
        // --------------

        const d = move_per_sec * dt;
        inline for (0.., @typeInfo(@TypeOf(curr_keys_down)).@"struct".field_names) |i, n| {
            if (@field(curr_keys_down, n)) {
                dirty = true;

                switch (i) {
                    0 => { // w
                        translate[0] -= d * s[1];
                        translate[2] += d * c[1];
                    },
                    1 => { // a
                        translate[0] += d * c[1];
                        translate[2] += d * s[1];
                    },
                    2 => { // s
                        translate[0] += d * s[1];
                        translate[2] -= d * c[1];
                    },
                    3 => { // d
                        translate[0] -= d * c[1];
                        translate[2] -= d * s[1];
                    },
                    4 => rotation[1] -= d * 0.3, // h
                    5 => rotation[0] += d * 0.3, // j
                    6 => rotation[0] -= d * 0.3, // k
                    7 => rotation[1] += d * 0.3, // l
                    8 => translate[1] -= d,
                    9 => translate[1] += d,
                    else => unreachable,
                }
                switch (i) {
                    // hjkl
                    4...7 => {
                        s = @sin(rotation);
                        c = @cos(rotation);
                        qmat = Quat.from_unit_and_angle(
                            .{ 1, 0, 0 },
                            rotation[0],
                        ).merge(Quat.from_unit_and_angle(
                            .{ 0, 1, 0 },
                            rotation[1],
                        )).mat4();
                        // pitch_roll_mat = utils.merge_mat4(
                        //     utils.roll_mat4(s[0], c[0]),
                        //     utils.pitch_mat4(s[1], c[1]),
                        // );
                    },
                    else => {},
                }
            }
        }

        // --------------
        //    pipeline
        // --------------

        // "move camera" by transforming the meshes.
        // simulate movement and camera rotation.
        if (dirty) {
            @memcpy(buf, cleared);
            @memset(zbuf, 1);

            var vi: usize = 0;
            for (meshes) |mesh_| {
                for (0..mesh_.mesh.len) |i| {
                    // vertex_buf[vi] =
                    //     utils.mul_mat4(
                    //         mesh_.mesh[i] + translate + mesh_.translate,
                    //         &pitch_roll_mat,
                    //     );
                    vertex_buf[vi] =
                        utils.mul_mat4(
                            mesh_.mesh[i] + translate + mesh_.translate,
                            &qmat,
                        );
                    vi += 1;
                }
            }
        }

        // draw things on the screen
        // world space -> backface cull -> project (clip space, divide, NDC)
        // -> clip -> screen space 2D -> rasterize
        if (dirty) {
            // dirty = false;
            var out_skip: usize = 0;
            for (meshes) |mesh_| {
                for (0..mesh_.faces.len / 3) |face_i| {
                    const face_start = 3 * face_i;
                    const tri = [_]Vec4{
                        vertex_buf[out_skip..][mesh_.faces[face_start + 0]],
                        vertex_buf[out_skip..][mesh_.faces[face_start + 1]],
                        vertex_buf[out_skip..][mesh_.faces[face_start + 2]],
                    };
                    if (tri[0][2] > 0 and tri[1][2] > 0 and tri[2][2] > 0) {
                        continue;
                    }
                    mesh_.rasterize(zbuf, face_start, tri, buf);
                }
                out_skip += mesh_.mesh.len;
            }
        }

        // ---------------------
        //     fps and flush
        // ---------------------

        frames += 1;
        fps_ns += @intCast(fr_until_now.toNanoseconds());

        // 500ms in ns
        if (fps_ns >= 500_000_000) {
            last_fps = (frames * 1_000_000_000) / fps_ns;
            frames = 0;
            fps_ns = 0;
        }
        const v = last_fps % 10000;
        inline for (.{ 1000, 100, 10, 1 }, 0..) |div, i| {
            const num: u8 = @intCast((v / div) % 10);
            term.put_cell_fg(buf, i, colors.RED, '0' + num);
        }

        try stdout.writeStreamingAll(init.io, framebuf[0 .. buf.len + buf_extra]);
        if (is_benchmarking) {
            break;
        }
    }
}

/// Draw line calculating slope and diffs.
fn draw_line(v0: anytype, v1: anytype, buf: []u8, rgb: colors.RGB) void {
    // -1 or 1
    const dx = v1[0] - v0[0];
    const dy = v1[1] - v0[1];
    const step: f32 = @max(@abs(dx), @abs(dy));
    if (step == 0) return;

    const stepX = dx / step;
    const stepY = dy / step;

    for (0..(@as(usize, @round(step))) + 1) |i| {
        const ii = @as(f32, @floatFromInt(i));
        const row = term.half_rows - @as(isize, @round(
            v0[1] + ii * stepY,
        ));
        const col = term.half_cols + @as(isize, @round(
            v0[0] + ii * stepX,
        ));
        if (row >= 0 and row < term.rows and col >= 0 and col < term.cols) {
            term.put_cell_fg(buf, @intCast(row * term.cols + col), rgb, '#');
        }
    }
}

inline fn draw_line3(v0: anytype, v1: anytype, v2: anytype, buf: []u8, rgb: colors.RGB) void {
    draw_line(v0, v1, buf, rgb);
    draw_line(v1, v2, buf, rgb);
    draw_line(v2, v0, buf, rgb);
}
