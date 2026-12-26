const std = @import("std");
const modlib = @import("modlib");

const testing = std.testing;
const allocator = testing.allocator;
const io = testing.io;

test "inject zip mod" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/zip-injection-test.zip", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(io);
}

test "inject hazemod" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/test.hazemod", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(testing.io);
}

test "inject prepatch" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/PreloadFix.hazemod", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(testing.io);
}

test "inject postpatch" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/PostpatchTest.hazemod", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(testing.io);
}

test "inject hazelib" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/HazeLib.hazemod", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(testing.io);
}

test "inject pak hazemod" {
    var handle = try modlib.ModLib.init("test/static/sandbox", allocator);
    defer handle.deinit();

    var mod = try modlib.Mod.load("test/static/mods/pak-test.hazemod", allocator);
    defer mod.deinit();

    try handle.queueMod(mod);

    try handle.installMods(io);
}
