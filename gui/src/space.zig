const std = @import("std");
const canvas = @import("native_sdk").canvas;
const engine = @import("engine.zig");

pub const Row = struct {
    id: usize = 0,
    buffer: canvas.TextBuffer(1200) = .{},
    pub fn label(self: *const Row) []const u8 {
        return self.buffer.text();
    }
};

const View = struct {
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
    running: bool = false,
    can_scan: bool = false,
    can_open: bool = false,
    location_buffer: canvas.TextBuffer(4096) = .{},
    status_buffer: canvas.TextBuffer(160) = .{},
    totals_buffer: canvas.TextBuffer(160) = .{},
    detail_buffer: canvas.TextBuffer(1200) = .{},
    skipped_buffer: canvas.TextBuffer(250) = .{},
    filter_buffer: canvas.TextBuffer(256) = .{},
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
        const bytes = try runtime.analyzeSpace(action, if (action == 13) self.filter() else "", &output);
        const parsed = try std.json.parseFromSlice(View, std.heap.page_allocator, bytes, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        const v = parsed.value;
        self.running = v.running;
        self.can_scan = v.can_scan;
        self.can_open = v.can_open;
        self.count = @min(v.rows.len, self.rows.len);
        for (v.rows[0..self.count], 0..) |row, i| {
            self.rows[i].id = i;
            self.rows[i].buffer.set(row);
        }
        self.location_buffer.set(v.location);
        self.status_buffer.set(v.status);
        self.totals_buffer.set(v.totals);
        self.detail_buffer.set(v.detail);
        self.skipped_buffer.set(v.skipped);
        self.filter_buffer.set(v.filter);
    }
};
