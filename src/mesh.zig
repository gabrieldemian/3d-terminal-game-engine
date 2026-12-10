const std = @import("std");
const Io = std.Io;
const clamp = std.math.clamp;
const mem = std.mem;
const expect = std.testing.expect;
const root = @import("root");

const zigimg = @import("zigimg");

const colors = @import("colors.zig");
const term = @import("term.zig");
const utils = @import("utils.zig");
const Vec4 = utils.Vec4;
const Vec3 = utils.Vec3;
const Vec2 = utils.Vec2;

const MeshKind = enum(u8) { texture, no_texture };

var mesh_textures: [256]MeshTexture = undefined;
var textures_len: u8 = 0;

pub const Mesh = struct {
    kind: MeshKind,
    /// index into specializations of `Mesh`.
    extra_index: u8,
    /// vertices
    mesh: []Vec4,
    /// faces. indexes `mesh`.
    faces: []usize,

    /// Roll and pitch angles.
    rotation: Vec2 = @splat(0),
    translate: Vec4 = @splat(0),

    quat: Vec4 = @splat(0),

    pub fn open(
        name: []const u8,
        arena: *std.heap.ArenaAllocator,
        io: Io,
    ) !Mesh {
        const gpa = arena.allocator();
        const file = try Io.Dir.cwd().openFile(io, name, .{});

        var buf = try gpa.alloc(u8, try file.length(io));
        const read = try file.readPositionalAll(io, buf, 0);
        const filebuf = buf[0..read];

        const faces: []usize = try gpa.alloc(usize, buf.len);
        const vertices: []Vec4 = try gpa.alloc(Vec4, buf.len);

        return try parse_no_texture(null, filebuf, faces, vertices);
    }

    pub fn rasterize(self: Mesh, ctx: *const root.RasterCtx) void {
        const tri = [_]Vec4{
            ctx.vertbuf[self.faces[ctx.face_start_i + 0]],
            ctx.vertbuf[self.faces[ctx.face_start_i + 1]],
            ctx.vertbuf[self.faces[ctx.face_start_i + 2]],
        };
        if (tri[0][2] > 0 and tri[1][2] > 0 and tri[2][2] > 0) {
            return;
        }
        if (utils.backface_cull(tri[0], tri[1], tri[2])) {
            return;
        }

        // original triangle before clipping
        const o0 = utils.project(tri[0]);
        const o1 = utils.project(tri[1]);
        const o2 = utils.project(tri[2]);

        if (utils.outside_frustum(o0, o1, o2)) {
            return;
        }

        const ndcs = utils.clip(o0, o1, o2);
        const light = utils.lumi2(tri[0], tri[1], tri[2]);

        for (0..ndcs.len / 3) |_i| {
            const i = _i * 3;

            const sp = &[3]Vec4{
                utils.screen_space(ndcs[i + 0]),
                utils.screen_space(ndcs[i + 1]),
                utils.screen_space(ndcs[i + 2]),
            };

            switch (self.kind) {
                .no_texture => Mesh.rasterize_notexture(
                    ctx,
                    sp,
                    light,
                ),
                .texture => mesh_textures[self.extra_index].rasterize(
                    ctx,
                    &[3]Vec4{
                        utils.screen_space(utils.to_ndc(o0)),
                        utils.screen_space(utils.to_ndc(o1)),
                        utils.screen_space(utils.to_ndc(o2)),
                    },
                    sp,
                    light,
                ),
            }
        }
    }

    fn rasterize_notexture(
        ctx: *const root.RasterCtx,
        sp: *const [3]Vec4,
        light: Vec3,
    ) void {
        const sp0 = sp[0];
        const sp1 = sp[1];
        const sp2 = sp[2];
        const x_min = @max(@as(i32, @floor(@min(sp0[0], sp1[0], sp2[0]))), -term.half_cols);
        const x_max = @min(@as(i32, @ceil(@max(sp0[0], sp1[0], sp2[0]))), term.half_cols);
        const y_min = @max(@as(i32, @floor(@min(sp0[1], sp1[1], sp2[1]))), -term.half_rows);
        const y_max = @min(@as(i32, @ceil(@max(sp0[1], sp1[1], sp2[1]))), term.half_rows);

        var topleft = Vec3{ @floatFromInt(x_min), @floatFromInt(y_min), 0 };
        topleft += @splat(0.5);

        const bias: Vec3 = .{
            if (is_top_left(sp1, sp2)) 0 else -0.0000001,
            if (is_top_left(sp2, sp0)) 0 else -0.0000001,
            if (is_top_left(sp0, sp1)) 0 else -0.0000001,
        };

        const inv_area = 1.0 / utils.edge_cross(sp0, sp1, sp2);
        const inv_area_vec = @as(Vec3, @splat(inv_area));

        var wleft = (Vec3{
            utils.edge_cross(sp1, sp2, topleft),
            utils.edge_cross(sp2, sp0, topleft),
            utils.edge_cross(sp0, sp1, topleft),
        } + bias);

        const dw_dx = Vec3{ sp1[1] - sp2[1], sp2[1] - sp0[1], sp0[1] - sp1[1] };
        const dw_dy = Vec3{ sp2[0] - sp1[0], sp0[0] - sp2[0], sp1[0] - sp0[0] };
        const zs = Vec3{ sp0[2], sp1[2], sp2[2] };

        const dz_dx = @reduce(.Add, dw_dx * zs * inv_area_vec);
        const dz_dy = @reduce(.Add, dw_dy * zs * inv_area_vec);
        var z_left = @reduce(.Add, wleft * zs * inv_area_vec);
        const color = colors.GREY * light;

        var y = y_min;
        while (y < y_max) : (y += 1) {
            const row_start = @as(usize, @intCast(term.half_rows - 1 - y)) * term.cols;
            var x = x_min;
            var w = wleft;
            var z = z_left;

            while (x < x_max) : ({
                x += 1;
                w += dw_dx;
                z += dz_dx;
            }) {
                if (w[0] < 0 or w[1] < 0 or w[2] < 0) {
                    continue;
                }
                const col: usize = @intCast(term.half_cols + x);
                if (z >= ctx.zbuf[row_start + col]) {
                    continue;
                }
                ctx.zbuf[row_start + col] = z;
                term.put_cell_bg(ctx.framebuf, row_start + col, color);
            }
            wleft += dw_dy;
            z_left += dz_dy;
        }
    }
};

pub const MeshTexture = struct {
    /// texture in UV coordinates
    uv: []Vec2,

    /// textures of each face. indexes `uv`.
    face_uvs: []usize,

    img: zigimg.Image,

    pub fn open(
        file_name: []const u8,
        texture_name: []const u8,
        arena: *std.heap.ArenaAllocator,
        io: Io,
    ) !Mesh {
        const gpa = arena.allocator();
        const file = try Io.Dir.cwd().openFile(io, file_name, .{});

        var buf = try gpa.alloc(u8, try file.length(io));
        const read = try file.readPositionalAll(io, buf, 0);
        const filebuf = buf[0..read];

        const verts: []usize = try gpa.alloc(usize, buf.len);
        const tris: []Vec4 = try gpa.alloc(Vec4, buf.len);
        const uv: []Vec2 = try gpa.alloc(Vec2, buf.len);
        const face_uvs: []usize = try gpa.alloc(usize, buf.len);

        var opts = ParseTexture{
            .face_uvs = face_uvs,
            .texture_name = texture_name,
            .arena = arena,
            .uv = uv,
            .io = io,
        };

        return try parse_no_texture(
            &opts,
            filebuf,
            verts,
            tris,
        );
    }

    pub fn rasterize(
        self: MeshTexture,
        ctx: *const root.RasterCtx,
        o: *const [3]Vec4,
        sp: *const [3]Vec4,
        light: Vec3,
    ) void {
        // screen space clipped triangle
        const sp0 = sp[0];
        const sp1 = sp[1];
        const sp2 = sp[2];

        // original/parent triangle, before clipping, in screen space
        const o0 = o[0];
        const o1 = o[1];
        const o2 = o[2];

        const x_min = @max(@as(i32, @floor(@min(sp0[0], sp1[0], sp2[0]))), -term.half_cols);
        const x_max = @min(@as(i32, @ceil(@max(sp0[0], sp1[0], sp2[0]))), term.half_cols);
        const y_min = @max(@as(i32, @floor(@min(sp0[1], sp1[1], sp2[1]))), -term.half_rows);
        const y_max = @min(@as(i32, @ceil(@max(sp0[1], sp1[1], sp2[1]))), term.half_rows);

        var topleft = Vec3{ @floatFromInt(x_min), @floatFromInt(y_min), 0 };
        topleft += @splat(0.5);

        const bias: Vec3 = .{
            if (is_top_left(sp1, sp2)) 0 else -0.0000001,
            if (is_top_left(sp2, sp0)) 0 else -0.0000001,
            if (is_top_left(sp0, sp1)) 0 else -0.0000001,
        };

        const inv_c_area = 1 / utils.edge_cross(o0, o1, o2);
        const inv_c_area_vec = @as(Vec3, @splat(inv_c_area));
        const inv_area = 1 / utils.edge_cross(sp0, sp1, sp2);
        const inv_area_vec = @as(Vec3, @splat(inv_area));

        var wleft = (Vec3{
            utils.edge_cross(sp1, sp2, topleft),
            utils.edge_cross(sp2, sp0, topleft),
            utils.edge_cross(sp0, sp1, topleft),
        } + bias);
        var wparent_left = Vec3{
            utils.edge_cross(o1, o2, topleft),
            utils.edge_cross(o2, o0, topleft),
            utils.edge_cross(o0, o1, topleft),
        } * inv_c_area_vec;

        const dw_dx = Vec3{ sp1[1] - sp2[1], sp2[1] - sp0[1], sp0[1] - sp1[1] };
        const dw_dy = Vec3{ sp2[0] - sp1[0], sp0[0] - sp2[0], sp1[0] - sp0[0] };
        const dwparent_dx = Vec3{
            o1[1] - o2[1], o2[1] - o0[1], o0[1] - o1[1],
        } * inv_c_area_vec;
        const dwparent_dy = Vec3{
            o2[0] - o1[0], o0[0] - o2[0], o1[0] - o0[0],
        } * inv_c_area_vec;

        const zs = Vec3{ sp0[2], sp1[2], sp2[2] };

        const dz_dx = @reduce(.Add, dw_dx * zs * inv_area_vec);
        const dz_dy = @reduce(.Add, dw_dy * zs * inv_area_vec);
        var z_left = @reduce(.Add, wleft * zs * inv_area_vec);

        const uv0 = self.uv[self.face_uvs[ctx.face_start_i + 0]];
        const uv1 = self.uv[self.face_uvs[ctx.face_start_i + 1]];
        const uv2 = self.uv[self.face_uvs[ctx.face_start_i + 2]];

        // UV range [0 1]
        // (0,0) bottom left (1, 1) top right
        const us = Vec3{ uv0[0], uv1[0], uv2[0] };
        const vs = Vec3{ uv0[1], uv1[1], uv2[1] };

        // clip space Ws
        const L = Vec3{ 1, 1, 1 } / Vec3{ o0[3], o1[3], o2[3] };

        var y = y_min;
        while (y < y_max) : (y += 1) {
            const row_start = @as(usize, @intCast(term.half_rows - 1 - y)) * term.cols;
            var x = x_min;
            var w = wleft;
            var wparent = wparent_left;
            var z = z_left;

            while (x < x_max) : ({
                x += 1;
                w += dw_dx;
                z += dz_dx;
                wparent += dwparent_dx;
            }) {
                if (w[0] < 0 or w[1] < 0 or w[2] < 0) {
                    continue;
                }
                const col: usize = @intCast(term.half_cols + x);
                if (z >= ctx.zbuf[row_start + col]) {
                    continue;
                }
                ctx.zbuf[row_start + col] = z;
                const wpersp = wparent * L;
                const denom = 1 / @reduce(.Add, wpersp);
                const u = @reduce(.Add, wpersp * us) * denom;
                const v = @reduce(.Add, wpersp * vs) * denom;
                const pixel = sample(Vec2{ u, v }, self.img);
                term.put_cell_bg(ctx.framebuf, row_start + col, pixel * light);
            }
            wleft += dw_dy;
            wparent_left += dwparent_dy;
            z_left += dz_dy;
        }
    }
};

fn open_texture(
    name: []const u8,
    arena: *std.heap.ArenaAllocator,
    io: Io,
) !zigimg.Image {
    var file = try std.Io.Dir.cwd().openFile(io, name, .{});
    const read_buffer =
        try arena.allocator().alloc(u8, try file.length(io));
    var image =
        try zigimg.Image.fromFile(arena.allocator(), io, file, read_buffer);
    try image.convert(arena.allocator(), .float32);
    for (image.pixels.float32) |*px| {
        // 0..1 -> 0..255
        px.*.r *= 255;
        px.*.g *= 255;
        px.*.b *= 255;
    }
    return image;
}

const ParseTexture = struct {
    face_uvs: []usize,
    texture_name: []const u8,
    arena: *std.heap.ArenaAllocator,
    uv: []Vec2,
    i_uv: usize = 0,
    io: Io,
};

fn parse_no_texture(
    opts: ?*ParseTexture,
    buf: []const u8,
    faces: []usize,
    vertices: []Vec4,
) !Mesh {
    var it_lines = mem.splitScalar(u8, buf, '\n');
    var i_vert: usize = 0;
    var i_face: usize = 0;
    var tmp: [8]usize = undefined;
    var tmp_texts: [8]usize = undefined;

    while (it_lines.next()) |line| {
        if (line.len < 1) continue;
        switch (line[0]) {
            'v' => {
                switch (line[1]) {
                    't' => {
                        if (opts) |o| {
                            var it = mem.tokenizeScalar(u8, line[2..], ' ');
                            o.uv[o.i_uv][0] = try std.fmt.parseFloat(f32, it.next().?);
                            o.uv[o.i_uv][1] = try std.fmt.parseFloat(f32, it.next().?);
                            o.i_uv += 1;
                        }
                        continue;
                    },
                    'n' => continue,
                    ' ' => {},
                    else => continue,
                }
                var it = mem.tokenizeScalar(u8, line[2..], ' ');
                vertices[i_vert][0] = try std.fmt.parseFloat(f32, it.next().?);
                vertices[i_vert][1] = try std.fmt.parseFloat(f32, it.next().?);
                vertices[i_vert][2] = try std.fmt.parseFloat(f32, it.next().?);
                vertices[i_vert][3] = 1;
                i_vert += 1;
            },

            'f' => {
                var it = mem.tokenizeScalar(u8, line[2..], ' ');
                var i: usize = 0;

                // iterate over spaces [1/1,2/3,3/4]
                outer: while (it.next()) |idx| : (i += 1) {
                    var it_vn = mem.tokenizeSequence(u8, idx, "//");
                    _ = it_vn.next().?;

                    // f v1//vn1 v2//vn2 v3//vn3 => vertex and normals but no texture
                    if (it_vn.next()) |pair| {
                        tmp[i] = try std.fmt.parseUnsigned(usize, pair, 10);
                        tmp_texts[i] = 1;
                        continue :outer;
                    }

                    var it_vtn = mem.tokenizeScalar(u8, idx, '/');

                    // f v1/vt1 v2/vt2 v3/vt3 => vertex and texture
                    // f v1/vt1/vn1 v2/vt2/vn2 v3/vt3/vn3 => ... and normals
                    if (it_vtn.next()) |vistring| {
                        const vi = try std.fmt.parseUnsigned(usize, vistring, 10);
                        tmp[i] = vi;
                        if (it_vtn.next()) |text_line| {
                            tmp_texts[i] = try std.fmt.parseUnsigned(usize, text_line, 10);
                        }
                        continue :outer;
                    }

                    // f v1 v2 v3
                    tmp[i] = try std.fmt.parseUnsigned(usize, idx, 10);
                    tmp_texts[i] = 1;
                }

                // break down quads (or more) into triangles
                var k: usize = 1;
                while (k + 1 < i) : (k += 1) {
                    // obj files are 1 index based, i disrespect this
                    faces[i_face + 0] = tmp[0] - 1;
                    faces[i_face + 1] = tmp[k] - 1;
                    faces[i_face + 2] = tmp[k + 1] - 1;
                    if (opts) |o| {
                        o.face_uvs[i_face + 0] = tmp_texts[0] - 1;
                        o.face_uvs[i_face + 1] = tmp_texts[k] - 1;
                        o.face_uvs[i_face + 2] = tmp_texts[k + 1] - 1;
                    }
                    i_face += 3;
                }
            },
            // g text => groups
            else => {},
        }
    }

    const extra_index = textures_len;

    if (opts) |o| {
        mesh_textures[textures_len] = .{
            .face_uvs = o.face_uvs[0..i_face],
            .uv = o.uv[0..o.i_uv],
            .img = try open_texture(o.texture_name, o.arena, o.io),
        };
        textures_len += 1;
    }

    return .{
        .kind = if (opts != null) .texture else .no_texture,
        .extra_index = extra_index,
        .mesh = vertices[0..i_vert],
        .faces = faces[0..i_face],
    };
}

inline fn sample(uv_: Vec2, img: zigimg.Image) colors.RGB {
    const uv = clamp(uv_, Vec2{ 0, 0 }, Vec2{ 1, 1 });
    const uv_wh = uv * Vec2{ @floatFromInt(img.width), @floatFromInt(img.height) };
    const tx = @min(@as(usize, @trunc(uv_wh[0])), img.width - 1);
    const ty = @min(@as(usize, @trunc(uv_wh[1])), img.height - 1);
    // flip Y because in UV 0 is bottom
    const y = img.height - 1 - ty;
    const pixel = img.pixels.float32[y * img.width + tx];
    return Vec3{ pixel.r, pixel.g, pixel.b };
}

test "parse" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const io = @constCast(&Io.Threaded.init(std.testing.allocator, .{})).io();
    const file = try Io.Dir.cwd().openFile(io, "cube_t.obj", .{});

    var buf: [30 * 20]u8 = undefined;
    const read = try file.readPositionalAll(io, &buf, 0);
    const slice = buf[0..read];

    var vertices: [8 * 3]Vec3 = undefined;
    var faces: [12 * 3]usize = undefined;
    const res = try parse_no_texture(slice, &faces, &vertices);

    const expected = [_]Vec3{
        // zig fmt: off
        .{  1,  1,  1 },
        .{ -1,  1,  1 },
        .{ -1, -1,  1 },
        .{  1, -1,  1 },
        .{ -1,  1, -1 },
        .{  1,  1, -1 },
        .{  1, -1, -1 },
        .{ -1, -1, -1 },
        // zig fmt: on
    };

    for (res.mesh, expected) |v, e| {
        try expect(v[0] == e[0]);
        try expect(v[1] == e[1]);
        try expect(v[2] == e[2]);
    }

    // obj files are 1 index based
    try expect(std.mem.eql(usize, res.faces, &[_]usize{
        0, 1, 2,
        0, 2, 3,
        4, 5, 6,
        4, 6, 7,
        0, 3, 6,
        0, 6, 5,
        1, 4, 7,
        1, 7, 2,
        1, 0, 5,
        1, 5, 4,
        2, 7, 6, // i 33 + 3 = 36
        2, 6, 3, // i 36
    }));
}

// top left convention to solve overdraw
inline fn is_top_left(start: anytype, end: anytype) bool {
    const e = end - start;
    return e[1] > 0 or (e[1] == 0 and e[0] < 0);
}
