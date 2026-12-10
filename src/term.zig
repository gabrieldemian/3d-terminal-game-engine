const std = @import("std");
const posix = std.posix;
const root = @import("root");

const colors = @import("colors.zig");
const utils = @import("utils.zig");

const ColorType = enum(u8) { fg = '3', bg = '4' };

pub const cell_size = 20;
pub var cols: u16 = 1;
pub var rows: u16 = 1;
pub var half_cols: i32 = 0;
pub var half_rows: i32 = 0;

pub var halfcolsrows = utils.Vec4{ 1, 1, 1, 1 };
pub var colsrows = utils.Vec2{ 1, 1 };
pub var aspect: f32 = 8;

// \x1b[38;2;25;10;200mtext_go_here
inline fn put_cell(buf: []u8, i: usize, rgb: colors.RGB, char: u8, code: ColorType) void {
    const r, const g, const b = @as(@Vector(3, u8), @trunc(rgb));
    buf[i * cell_size ..][0..cell_size].* = .{
        0x1b,          '[',                 @backingInt(code),   '8',          ';',           '2',                 ';',
        '0' + r / 100, '0' + (r / 10) % 10, '0' + r % 10,        ';',          '0' + g / 100, '0' + (g / 10) % 10, '0' + g % 10,
        ';',           '0' + b / 100,       '0' + (b / 10) % 10, '0' + b % 10, 'm',           char,
    };
}

pub inline fn put_cell_fg(buf: []u8, i: usize, rgb: colors.RGB, char: u8) void {
    put_cell(buf, i, @round(rgb), char, .fg);
}

pub inline fn put_cell_bg(buf: []u8, i: usize, rgb: colors.RGB) void {
    put_cell(buf, i, std.math.clamp(@round(rgb), colors.BLACK, colors.WHITE), ' ', .bg);
}

pub inline fn put_clear_cell(buf: []u8, i: usize) void {
    buf[i * cell_size ..][0..cell_size].* = "\x1b[00000000;000;000m ".*;
}

var orig: posix.termios = undefined;

pub fn raw_mode() !void {
    orig = try posix.tcgetattr(posix.STDIN_FILENO);
    var raw = orig;
    raw.lflag.ICANON = false;
    raw.lflag.ECHO = false;
    raw.iflag.IXON = false;
    raw.cc[@backingInt(posix.V.MIN)] = 0;
    raw.cc[@backingInt(posix.V.TIME)] = 0;
    try posix.tcsetattr(posix.STDIN_FILENO, .NOW, raw);
}

pub fn leave_raw_mode() !void {
    posix.tcsetattr(posix.STDIN_FILENO, .NOW, orig) catch {};
}

fn handle_sigint(_: posix.SIG) callconv(.c) void {
    root.should_quit = true;
}

fn handle_sigwinch(_: posix.SIG) callconv(.c) void {
    root.should_resize = true;
}

pub fn handle_signals() void {
    const action_sigint = posix.Sigaction{
        .flags = 0,
        .mask = posix.sigemptyset(),
        .handler = .{ .handler = handle_sigint },
    };
    posix.sigaction(posix.SIG.INT, &action_sigint, null);
    const action_sigwinch = posix.Sigaction{
        .flags = 0,
        .mask = posix.sigemptyset(),
        .handler = .{ .handler = handle_sigwinch },
    };
    posix.sigaction(posix.SIG.WINCH, &action_sigwinch, null);
}

pub fn init(stdout: std.Io.File, io: std.Io) !void {
    const toflush = [_]u8{
        0x1b, '[', '?', '2', '5', 'l', // hide cursor
        0x1b, '[', '>', '1', '0', 'u', // kitty keyboard protocol
    };
    try stdout.writeStreamingAll(io, &toflush);
}

pub fn deinit(stdout: std.Io.File, io: std.Io) !void {
    // show cursor, clear screen, place cursor at the top,
    // remove kitty keyboard protocol flag
    return stdout.writeStreamingAll(io, "\x1b[2J\x1b[H\x1b[?25h\x1b[<u");
}

var winsize: posix.winsize = undefined;

pub fn resize(stdout: std.Io.File) void {
    // get new window size
    _ = posix.system.ioctl(
        stdout.handle,
        posix.T.IOCGWINSZ,
        @intFromPtr(&winsize),
    );
    if (winsize.col != cols or winsize.row != rows) {
        cols = winsize.col;
        rows = winsize.row;
        half_cols = cols / 2;
        half_rows = rows / 2;
        halfcolsrows = .{ @floatFromInt(half_cols), @floatFromInt(half_rows), 1, 1 };
        colsrows = .{ @floatFromInt(cols), @floatFromInt(rows) };
        aspect = colsrows[0] / (colsrows[1] * 2);
        utils.projection_matrix = utils.proj_mat(utils.top * aspect);
    }
}
