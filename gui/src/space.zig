const std = @import("std");
const canvas = @import("native_sdk").canvas;
const engine = @import("engine.zig");

pub const Row = struct {
    id: u64 = 0,
    fraction: f32 = 0,
    selected: bool = false,
    buffer: canvas.TextBuffer(1200) = .{},
    pub fn label(self: *const Row) []const u8 {
        return self.buffer.text();
    }
};

const View = struct {
    volume: []const u8,
    notice: []const u8,
    kind: usize,
    kinds: []const []const u8,
    row_ids: []const u64,
    selected: ?u64,
    fractions: []const f32,
    can_reveal: bool,
    can_back: bool,
    scanned: bool,
    location: []const u8,
    status: []const u8,
    totals: []const u8,
    detail: []const u8,
    skipped: []const u8,
    filter: []const u8,
    rows: []const []const u8,
    running: bool,
    can_scan: bool,
    can_open: bool,
};

pub const Space = struct {
    rows: [8]Row = @splat(.{}),
    count: usize = 0,
    selection: ?u64 = null,
    running: bool = false,
    can_scan: bool = false,
    can_open: bool = false,
    can_reveal: bool = false,
    can_back: bool = false,
    scanned: bool = false,
    volume_buffer: canvas.TextBuffer(128) = .{},
    kind_buffer: canvas.TextBuffer(32) = .{},
    location_buffer: canvas.TextBuffer(4096) = .{},
    status_buffer: canvas.TextBuffer(160) = .{},
    totals_buffer: canvas.TextBuffer(160) = .{},
    detail_buffer: canvas.TextBuffer(1200) = .{},
    skipped_buffer: canvas.TextBuffer(250) = .{},
    filter_buffer: canvas.TextBuffer(256) = .{},
    pub fn volume(self: *const Space) []const u8 {
        return self.volume_buffer.text();
    }
    pub fn kind(self: *const Space) []const u8 {
        return self.kind_buffer.text();
    }
    pub fn location(self: *const Space) []const u8 {
        return self.location_buffer.text();
    }
    pub fn status(self: *const Space) []const u8 {
        return self.status_buffer.text();
    }
    pub fn totals(self: *const Space) []const u8 {
        return self.totals_buffer.text();
    }
    pub fn detail(self: *const Space) []const u8 {
        return self.detail_buffer.text();
    }
    pub fn skipped(self: *const Space) []const u8 {
        return self.skipped_buffer.text();
    }
    pub fn filter(self: *const Space) []const u8 {
        return self.filter_buffer.text();
    }

    pub fn update(self: *Space, runtime: *engine.Runtime, action: u32) !void {
        var output: [65536]u8 = undefined;
        var token: [20]u8 = undefined;
        const input = switch (action) {
            13 => self.filter(),
            26, 27, 29 => try std.fmt.bufPrint(&token, "{d}", .{self.selection orelse return}),
            else => "",
        };
        const bytes = try runtime.analyzeSpace(action, input, &output);
        const parsed = try std.json.parseFromSlice(View, std.heap.page_allocator, bytes, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        const v = parsed.value;
        self.running = v.running;
        self.can_scan = v.can_scan;
        self.can_open = v.can_open;
        self.can_back = v.can_back;
        self.can_reveal = v.can_reveal;
        self.scanned = v.scanned;
        self.volume_buffer.set(v.volume);
        self.kind_buffer.set(if (v.kind < v.kinds.len) v.kinds[v.kind] else "All types");
        self.selection = v.selected;
        self.count = @min(v.row_ids.len, v.rows.len, self.rows.len);
        for (v.rows[0..self.count], 0..) |row, i| {
            self.rows[i].id = v.row_ids[i];
            self.rows[i].selected = v.selected == v.row_ids[i];
            self.rows[i].fraction = if (i < v.fractions.len) v.fractions[i] else 0;
            self.rows[i].buffer.set(std.mem.trimStart(u8, row, "> "));
        }
        self.location_buffer.set(v.location);
        self.status_buffer.set(if (v.notice.len == 0) v.status else v.notice);
        self.totals_buffer.set(v.totals);
        self.detail_buffer.set(v.detail);
        self.skipped_buffer.set(v.skipped);
        self.filter_buffer.set(v.filter);
    }
};
