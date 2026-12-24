const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    //piece table buffer module
    const pt_buffer_mod = b.addModule("pt", .{
        .root_source_file = b.path("src/pt_buffer/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const teboki_mod = b.addModule("teboki", .{
        .root_source_file = b.path("src/main.zig"),
        .optimize = optimize,
        .target = target,
        .imports = &.{
            .{ .name = "pt", .module = pt_buffer_mod },
        },
    });

    // executable
    const teboki = b.addExecutable(.{
        .name = "boki",
        .root_module = teboki_mod,
    });

    const test_step = b.step("test", "Run library tests");
    const modules = [_]struct { name: []const u8, module: *std.Build.Module }{
        .{ .name = "pt_buffer", .module = pt_buffer_mod },
    };

    for (modules) |m| {
        const t = b.addTest(.{
            .name = m.name,
            .root_module = m.module,
        });
        const run_t = b.addRunArtifact(t);

        const named = b.step(b.fmt("test-{s}", .{m.name}), b.fmt("Run {s} tests", .{m.name}));
        named.dependOn(&run_t.step);
        test_step.dependOn(&run_t.step);
    }

    b.installArtifact(teboki);
}
