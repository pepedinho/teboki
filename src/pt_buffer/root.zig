const std = @import("std");

const Source = enum(u8) { original, add };

const Piece = struct {
    source: Source,
    start: u64,
    len: u64,
};

pub const PieceTable = struct {
    original: []const u8,
    mapped: ?[]align(std.heap.page_size_min) const u8 = null,
    add: std.ArrayList(u8) = .empty,
    pieces: std.ArrayList(Piece) = .empty,
    total_len: u64 = 0,

    const Self = @This();

    pub fn initFromByte(allocator: std.mem.Allocator, bytes: []const u8) !PieceTable {
        var pt: PieceTable = .{
            .original = bytes,
            .total_len = bytes.len,
        };

        if (bytes.len > 0) {
            try pt.pieces.append(allocator, .{
                .source = .original,
                .start = 0,
                .len = bytes.len,
            });
        }
        return pt;
    }

    pub fn initFromFile(io: std.Io, allocator: std.mem.Allocator, file: std.Io.File) !PieceTable {
        const size = try file.length(io);
        if (size == 0) return .{ .original = &.{}, .total_len = 0 };

        const mapped = try std.posix.mmap(
            null,
            size,
            .{ .READ = true },
            .{ .TYPE = .PRIVATE },
            file.handle,
            0,
        );

        var pt: Self = .{
            .original = mapped,
            .mapped = mapped,
            .total_len = size,
        };

        try pt.pieces.append(allocator, .{
            .source = .original,
            .start = 0,
            .len = size,
        });

        return pt;
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        if (self.mapped) |m| std.posix.munmap(m);
        self.add.deinit(allocator);
        self.pieces.deinit(allocator);
    }

    pub fn len(self: *const Self) u64 {
        return self.total_len;
    }

    pub fn writeTo(self: *const Self, writer: *std.Io.Writer) !void {
        for (self.pieces.items) |p| {
            const src = if (p.source == .original) self.original else self.add.items;
            try writer.writeAll(src[p.start .. p.start + p.len]);
        }
    }

    pub fn replace(self: *Self, allocator: std.mem.Allocator, start: u64, end: u64, bytes: []const u8) !void {
        try self.deleteRange(allocator, start, end);
        try self.insertAt(allocator, start, bytes);
    }

    pub fn insert(self: *Self, allocator: std.mem.Allocator, offset: u64, bytes: []const u8) !void {
        return self.insertAt(allocator, offset, bytes);
    }

    pub fn delete(self: *Self, allocator: std.mem.Allocator, start: u64, end: u64) !void {
        return self.deleteRange(allocator, start, end);
    }

    /// Translate a document offset in a table position.
    fn findPiece(self: *const Self, offset: u64) struct { idx: usize, local: u64 } {
        var cur: usize = 0;
        for (self.pieces.items, 0..) |p, i| {
            const end = cur + p.len;
            if (offset < end) return .{ .idx = i, .local = offset - cur };
            cur = end;
        }

        return .{ .idx = self.pieces.items.len, .local = 0 };
    }

    /// Split pieces[idx] at the index local
    fn splitAt(self: *Self, allocator: std.mem.Allocator, idx: usize, local: u64) !void {
        if (idx >= self.pieces.items.len) return error.OutOfBounds;
        const p = self.pieces.items[idx];
        self.pieces.items[idx] = .{ .source = p.source, .start = p.start, .len = local };
        try self.pieces.insert(
            allocator,
            idx + 1,
            .{ .source = p.source, .start = p.start + local, .len = p.len - local },
        );
    }

    fn insertAt(self: *Self, allocator: std.mem.Allocator, offset: u64, bytes: []const u8) !void {
        if (bytes.len == 0) return;
        if (offset > self.total_len) return error.OutOfBounds;

        const add_start: u64 = self.add.items.len;
        try self.add.appendSlice(allocator, bytes);

        var i_l = self.findPiece(offset);

        if (i_l.local > 0) {
            try self.splitAt(allocator, i_l.idx, i_l.local);
            i_l.idx += 1;
        }

        try self.pieces.insert(allocator, i_l.idx, .{
            .source = .add,
            .start = add_start,
            .len = bytes.len,
        });

        try self.mergeArround(i_l.idx);
        self.total_len += bytes.len;
    }

    fn mergeable(a: Piece, b: Piece) bool {
        return a.source == b.source and a.start + a.len == b.start;
    }

    fn mergeArround(self: *Self, idx: usize) !void {
        if (idx >= self.pieces.items.len) return;
        var i = idx;
        if (i > 0 and mergeable(self.pieces.items[i - 1], self.pieces.items[i])) {
            self.pieces.items[i - 1].len += self.pieces.items[i].len;
            _ = self.pieces.orderedRemove(i);
            i -= 1;
        }
        if (i + 1 < self.pieces.items.len and mergeable(self.pieces.items[i], self.pieces.items[i + 1])) {
            self.pieces.items[i].len += self.pieces.items[i + 1].len;
            _ = self.pieces.orderedRemove(i + 1);
        }
    }

    fn deleteRange(self: *Self, allocator: std.mem.Allocator, start: u64, end: u64) !void {
        if (start == end) return;
        if (start > end or end > self.total_len) return error.OutOfBounds;

        const first = self.findPiece(start);
        const last = self.findPiece(end);

        var end_boundary = last.idx;
        if (last.local > 0) {
            try self.splitAt(allocator, last.idx, last.local);
            end_boundary += 1;
        }

        var start_boundary = first.idx;
        if (first.local > 0) {
            try self.splitAt(allocator, first.idx, first.local);
            start_boundary += 1;
            if (first.idx < end_boundary) end_boundary += 1;
        }

        self.pieces.replaceRangeAssumeCapacity(start_boundary, end_boundary - start_boundary, &.{});

        try self.mergeArround(start_boundary);
        self.total_len -= (end - start);
    }
};

fn expectText(pt: *const PieceTable, allocator: std.mem.Allocator, expected: []const u8) !void {
    var aw = std.Io.Writer.Allocating.init(allocator);
    defer aw.deinit();
    try pt.writeTo(&aw.writer);
    try std.testing.expectEqualStrings(expected, aw.written());
    try std.testing.expectEqual(@as(u64, expected.len), pt.len());
}

fn checkInvariants(pt: *const PieceTable) !void {
    var sum: u64 = 0;
    for (pt.pieces.items, 0..) |p, i| {
        try std.testing.expect(p.len > 0); // I1
        const src = if (p.source == .original) pt.original else pt.add.items;
        try std.testing.expect(p.start + p.len <= src.len); // I2
        if (i > 0) {
            const prev = pt.pieces.items[i - 1];
            try std.testing.expect(!(prev.source == p.source and prev.start + prev.len == p.start)); // I4
        }
        sum += p.len;
    }
    try std.testing.expectEqual(sum, pt.total_len); // I3
}

test "init and read only" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try expectText(&pt, alloc, "Hello World");
    try checkInvariants(&pt);
    try std.testing.expectEqual(@as(usize, 1), pt.pieces.items.len);
}

test "insert big between Hello and World" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);

    var offset: u64 = 6;
    for ("big ") |c| {
        try pt.insert(alloc, offset, &.{c});
        offset += 1;
        try checkInvariants(&pt);
    }
    try expectText(&pt, alloc, "Hello big World");
    try std.testing.expectEqual(@as(usize, 4), pt.add.items.len);
    try std.testing.expectEqual(@as(usize, 3), pt.pieces.items.len);
}

test "insert at edges and on empty buffer" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "");
    defer pt.deinit(alloc);
    try pt.insert(alloc, 0, "abc");
    try pt.insert(alloc, 0, "X");
    try pt.insert(alloc, pt.len(), "!");
    try expectText(&pt, alloc, "Xabc!");
    try checkInvariants(&pt);
}

test "insert inside a piece" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try pt.insert(alloc, 2, "ZZ");
    try expectText(&pt, alloc, "HeZZllo World");
    try checkInvariants(&pt);
}

test "delete inside one piece" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try pt.delete(alloc, 3, 8);
    try expectText(&pt, alloc, "Helrld");
    try checkInvariants(&pt);
}

test "delete exact add piece merges back to original" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try pt.insert(alloc, 6, "big ");
    try pt.delete(alloc, 6, 10);
    try expectText(&pt, alloc, "Hello World");
    try std.testing.expectEqual(@as(usize, 1), pt.pieces.items.len);
    try std.testing.expectEqual(@as(usize, 4), pt.add.items.len);
    try checkInvariants(&pt);
}

test "delete across three pieces" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try pt.insert(alloc, 6, "big ");
    try pt.delete(alloc, 3, 12);
    try expectText(&pt, alloc, "Helrld");
    try checkInvariants(&pt);
}

test "delete everything and replace" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    try pt.replace(alloc, 6, 11, "Zig");
    try expectText(&pt, alloc, "Hello Zig");
    try pt.delete(alloc, 0, pt.len());
    try expectText(&pt, alloc, "");
    try std.testing.expectEqual(@as(usize, 0), pt.pieces.items.len);
    try checkInvariants(&pt);
}

test "utf8 is byte transparent" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "café");
    defer pt.deinit(alloc);
    try std.testing.expectEqual(@as(u64, 5), pt.len());
    try pt.insert(alloc, 5, "!");
    try expectText(&pt, alloc, "café!");
    try checkInvariants(&pt);
}

test "out of bounds" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello");
    defer pt.deinit(alloc);
    try std.testing.expectError(error.OutOfBounds, pt.insert(alloc, 6, "x"));
    try std.testing.expectError(error.OutOfBounds, pt.delete(alloc, 3, 2));
    try std.testing.expectError(error.OutOfBounds, pt.delete(alloc, 0, 6));
}

test "fuzz against naive ArrayList" {
    const alloc = std.testing.allocator;
    var pt: PieceTable = try .initFromByte(alloc, "Hello World");
    defer pt.deinit(alloc);
    var model: std.ArrayList(u8) = .empty;
    defer model.deinit(alloc);
    try model.appendSlice(alloc, "Hello World");

    var prng = std.Random.DefaultPrng.init(0x12345678);
    const rand = prng.random();
    const alphabet = "abcdefghij\n ";

    for (0..10_000) |_| {
        const start = rand.intRangeAtMost(usize, 0, model.items.len);
        const end = rand.intRangeAtMost(usize, start, model.items.len);
        var payload: [8]u8 = undefined;
        const n = rand.intRangeAtMost(usize, 0, payload.len);
        for (0..n) |k| payload[k] = alphabet[rand.uintLessThan(usize, alphabet.len)];

        try pt.replace(alloc, start, end, payload[0..n]);
        try model.replaceRange(alloc, start, end - start, payload[0..n]);

        try expectText(&pt, alloc, model.items);
        try checkInvariants(&pt);
    }
}
