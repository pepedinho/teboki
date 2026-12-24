const std = @import("std");
const pt = @import("pt");

pub fn main(init: std.process.Init) !void {
    _ = init;
    std.debug.print("je test des trucs\n", .{});
}
