const std = @import("std");
const common = @import("../root.zig");
const scriptedit = @import("../parser/scriptedit.zig");
const threadmap = @import("threadmap.zig");

const Error = common.Error;
const ScriptEdit = scriptedit.ScriptEdit;
const ThreadMap = threadmap.ThreadMap;

const Scope = scriptedit.Scope;
const Operation = scriptedit.Operation;

const Window = struct {
    start: usize = 0,
    end: usize = 0,
};

pub fn executeEdit(dir: []const u8, step: *ScriptEdit, map: *ThreadMap, definitions: *std.array_hash_map.String([]const u8), allocator: std.mem.Allocator, io: std.Io) Error!void {
    defer {
        step.deinit(allocator);
        allocator.destroy(step);
    }

    var mutex = map.getOrCreate(io, allocator, step.file) catch return Error.OutOfMemory;
    mutex.lockUncancelable(io);
    defer mutex.unlock(io);

    const path = allocator.print("{s}{s}", .{ dir, step.file }) catch return Error.OutOfMemory;
    defer allocator.free(path);

    const parent_dir = std.Io.Dir.path.dirname(path) orelse ".";
    std.Io.Dir.cwd().createDirPath(io, parent_dir) catch return Error.FileOpenFailure;

    var file = std.Io.Dir.cwd().createFile(io, path, .{
        .lock = .exclusive,
        .read = true,
        .truncate = false,
    }) catch return Error.FileOpenFailure;
    defer file.close(io);

    const file_length = file.length(io) catch return Error.FileReadError;
    const file_contents = allocator.alloc(u8, file_length) catch return Error.OutOfMemory;
    defer allocator.free(file_contents);

    var reader = file.reader(io, file_contents);
    reader.interface.readSliceAll(file_contents) catch return Error.FileReadError;

    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);
    buf.appendSlice(allocator, file_contents) catch return Error.OutOfMemory;

    try resolveEdit(step, &buf, definitions, allocator);

    var writer = file.writer(io, file_contents);
    writer.interface.writeAll(buf.items) catch return Error.FileWriteError;
    writer.end() catch return Error.FileWriteError;
}


fn resolveEdit(edit: *ScriptEdit, buffer: *std.ArrayList(u8), definitions: *std.array_hash_map.String([]const u8), allocator: std.mem.Allocator) Error!void {
    const data = try expandData(edit.data, definitions, allocator);
    defer allocator.free(data);
    
    switch(edit.operation) {
        .REPLACE => switch (edit.target.scope) {
            .AUTO, .GLOBAL => if(edit.target.target) |t| {
                var window: Window = .{
                    .end = buffer.items.len,
                };

                switch (t.scope) {
                    .CLASS => window = try getClassWindow(window, buffer, t.identifier, allocator),
                    .FUNCTION => window = try getFunctionWindow(window, buffer, t.identifier, allocator),
                    .PROPERTY => window = try getPropertyWindow(window, buffer, t.identifier, allocator),
                    .ENUM => window = try getEnumWindow(window, buffer, t.identifier, allocator),

                    else => return Error.SyntaxError,
                }

                buffer.replaceRange(allocator, window.start, window.end - window.start, data) catch return Error.FileWriteError;
            } else if(edit.target.scope == .GLOBAL) { //replace entire file in global scope
                buffer.clearRetainingCapacity();
                buffer.appendSlice(allocator, data) catch return Error.OutOfMemory;
            } else return Error.SyntaxError,

            .CLASS => if(edit.target.target) |t| {
                var window: Window = .{
                    .end = buffer.items.len,
                };
                window = try getClassWindow(window, buffer, edit.target.identifier, allocator);

                switch (t.scope) {
                    .FUNCTION => window = try getFunctionWindow(window, buffer, t.identifier, allocator),
                    .PROPERTY => window = try getPropertyWindow(window, buffer, t.identifier, allocator),
                    .ENUM => window = try getEnumWindow(window, buffer, t.identifier, allocator),
                    .CLASS => {},

                    else => return Error.SyntaxError,
                }

                buffer.replaceRange(allocator, window.start, window.end - window.start, data) catch return Error.FileWriteError;
            } else return Error.SyntaxError,

            else => return Error.SyntaxError,
        },

        .ADD => switch (edit.target.scope) {
            .IMPORT => { //append data at the top of the file
                buffer.insertSlice(allocator, 0, data) catch return Error.FileWriteError;
            },

            .GLOBAL => { //append data at the end of the file
                buffer.appendSlice(allocator, data) catch return Error.FileWriteError;
            },

            .AUTO, .CLASS => {
                var window: Window = .{
                    .end = buffer.items.len,
                };

                const auto = (edit.target.scope == .AUTO);

                if(edit.target.target) |t| switch (t.scope) {
                    .FUNCTION, .ENUM, .PROPERTY => {
                        if(!auto) {
                            window = try getClassWindow(window, buffer, edit.target.identifier, allocator);
                        } else {
                            window = try getFirstClassWindow(window, buffer);
                        }

                        buffer.insertSlice(allocator, window.end - 1, data) catch return Error.FileWriteError;
                    },

                    .PREFUNCTION => { //prepatch
                        if(!auto) window = try getClassWindow(window, buffer, edit.target.identifier, allocator);

                        window = try getFunctionWindow(window, buffer, t.identifier, allocator);
                        window = try getFunctionBodyWindow(window, buffer);

                        buffer.insertSlice(allocator, window.start, data) catch return Error.FileWriteError;
                        buffer.insert(allocator, window.start, '\n') catch return Error.FileWriteError;
                    },

                    .POSTFUNCTION => { //postpatch
                        if(!auto) window = try getClassWindow(window, buffer, edit.target.identifier, allocator);

                        window = try getFunctionWindow(window, buffer, t.identifier, allocator);
                        try postpatchFunction(window, buffer, data, allocator);
                    },

                    else => return Error.SyntaxError,
                } else return Error.SyntaxError;
            },

            else => return Error.SyntaxError,
        },

        .NONE => return Error.SyntaxError,
    }
}

fn findString(window: Window, buffer: *std.ArrayList(u8), string: []const u8) ?usize {
    if (string.len == 0 or window.end - window.start < string.len) return null;

    for(window.start..window.end - string.len + 1) |i| {
        if (std.mem.startsWith(u8, buffer.items[i..window.end], string)) {
            if(i > 0) switch(buffer.items[i - 1]) {
                ' ', '\t', '\r', '\n', ';', '{', '}' => {},
                else => continue,
            };
            return i;
        }
    }
    return null;
}

fn findClosingBracket(window: Window, buffer: *std.ArrayList(u8)) ?usize {
    var count: usize = 0;
    for(window.start..window.end) |i| {
        if (buffer.items[i] == '{') count += 1;
        if (buffer.items[i] == '}') count -= 1;
        if (count == 0) return i;
    }

    return null;
}

fn getFirstClassWindow(window: Window, buffer: *std.ArrayList(u8)) Error!Window {
    var win: Window = .{
        .start = window.start,
        .end = window.end,
    };

    if(findString(win, buffer, "class")) |s| {
        win.start = s;

        for(s..win.end) |i| {
            if (buffer.items[i] == '{') {
                win.start = i;
                if (findClosingBracket(win, buffer)) |end| {
                    var j = s;
                    while (j >= window.start) : (j -= 1) {
                        if (buffer.items[j] == '\n') {
                            win.start = j + 1;
                            break;
                        }
                    }
                    win.end = end + 1;
                    return win;
                }
                return Error.ClassNotFound;
            }
        }
        return Error.PropertyNotFound;

    } else return Error.ClassNotFound;
}

fn getClassWindow(window: Window, buffer: *std.ArrayList(u8), identifier: []const u8, allocator: std.mem.Allocator) Error!Window {
    var win: Window = .{
        .start = window.start,
        .end = window.end,
    };

    const class_def = allocator.print("class {s}", .{identifier}) catch return Error.OutOfMemory;
    defer allocator.free(class_def);

    while (true) {
        if (findString(win, buffer, class_def)) |s| {
            for(s..win.end) |i| {
                if (buffer.items[i] == '{') {
                    win.start = i;
                    if (findClosingBracket(win, buffer)) |end| {
                        var j = s;
                        while (j > window.start) : (j -= 1) {
                            if (buffer.items[j - 1] == '\n') {
                                win.start = j;
                                break;
                            }
                        }

                        win.end = end + 1;
                        return win;
                    }
                    return Error.ClassNotFound;
                }
            }
            return Error.ClassNotFound;
        } else {
            return Error.ClassNotFound;
        }
    }
}

fn getPropertyWindow(window: Window, buffer: *std.ArrayList(u8), identifier: []const u8, allocator: std.mem.Allocator) Error!Window {
    var win: Window = .{
        .start = window.start,
        .end = window.end,
    };

    const property_def = allocator.print("{s} =", .{identifier}) catch return Error.OutOfMemory;
    const property_def_nospace = allocator.print("{s}=", .{identifier}) catch return Error.OutOfMemory;
    defer allocator.free(property_def);
    defer allocator.free(property_def_nospace);

    const start = findString(win, buffer, property_def) orelse findString(win, buffer, property_def_nospace);

    if (start) |s| {
        for(s..win.end) |i| {
            if (buffer.items[i] == ';') {
                win.start = i;
                var j = s;

                while (j > window.start) : (j -= 1) {
                    if (buffer.items[j - 1] == '\n') {
                        win.start = j;
                        break;
                    }
                }

                win.end = i + 1;
                return win;
            }
        }
        return Error.PropertyNotFound;
    } else {
        return Error.PropertyNotFound;
    }
}

fn getEnumWindow(window: Window, buffer: *std.ArrayList(u8), identifier: []const u8, allocator: std.mem.Allocator) Error!Window {
    var win: Window = .{
        .start = window.start,
        .end = window.end,
    };

    const enum_def = allocator.print("enum {s}", .{identifier}) catch return Error.OutOfMemory;
    defer allocator.free(enum_def);

    while (true) {
        if (findString(win, buffer, enum_def)) |s| {
            for(s..win.end) |i| {
                if (buffer.items[i] == '{') {
                    win.start = i;
                    if (findClosingBracket(win, buffer)) |end| {
                        var j = s;
                        while (j > window.start) : (j -= 1) {
                            if (buffer.items[j - 1] == '\n') {
                                win.start = j;
                                break;
                            }
                        }

                        win.end = end + 1;
                        return win;
                    }
                    return Error.EnumNotFound;
                }
            }
            return Error.EnumNotFound;
        } else {
            return Error.EnumNotFound;
        }
    }
}

fn getFunctionWindow(window: Window, buffer: *std.ArrayList(u8), identifier: []const u8, allocator: std.mem.Allocator) Error!Window {
    var win: Window = .{
        .start = window.start,
        .end = window.end,
    };

    const function_def = allocator.print("{s}(", .{identifier}) catch return Error.OutOfMemory;
    defer allocator.free(function_def);

    while (true) {
        if (findString(win, buffer, function_def)) |s| {
            for(s..win.end) |i| {
                if (buffer.items[i] == '{') {
                    win.start = i;
                    if (findClosingBracket(win, buffer)) |end| {
                        var j = s;
                        while (j > window.start) : (j -= 1) {
                            if (buffer.items[j - 1] == '\n') {
                                win.start = j;
                                break;
                            }
                        }

                        win.end = end + 1;
                        return win;
                    }
                    return Error.FunctionNotFound;
                }

                if (buffer.items[i] == ';') {
                    break;
                }
            }

            win.start = s + 1;
        } else {
            return Error.FunctionNotFound;
        }
    }
}

fn getFunctionBodyWindow(window: Window, buffer: *std.ArrayList(u8)) Error!Window {
    for(window.start..window.end) |i| {
        if(buffer.items[i] == '{') {
            return .{
                .start = i + 1,
                .end = window.end,
            };
        }
    }

    return Error.FunctionNotFound;
}

fn getNextReturn(window: Window, buffer: *std.ArrayList(u8)) ?Window {
    const win1 = findString(window, buffer, "return ");
    const win2 = findString(window, buffer, "return;");

    var start = window.start;
    if(win1 != null) {
        if(win2 != null) {
            start = @min(win1.?, win2.?);
        } else {
            start = win1.?;
        }
    } else {
        if(win2) |w| {
            start = w;
        } else return null;
    }

    return .{
        .end = window.end,
        .start = start,
    };
}

fn postpatchFunction(window: Window, buffer: *std.ArrayList(u8), data: []const u8, allocator: std.mem.Allocator) Error!void {
    const inserted_len = data.len + 1;
    var current_end = window.end;
    var win = getNextReturn(window, buffer);
    while(win != null) {
        var scopeInjection = false;

        var current_start = win.?.start;
        var i: usize = win.?.start;
        
        while(i > window.start) : (i -= 1) {
            switch(buffer.items[i]) {
                '{', ';' => {
                    break;
                },

                ')' => {
                    scopeInjection = true;
                    buffer.insertSlice(allocator, i + 1, " {") catch return Error.FileWriteError;
                    current_end += 2;
                    break;
                },

                else => continue,
            }
        } else return Error.FunctionNotFound;

        if(scopeInjection) {
            var err = true;
            for(buffer.items[current_start..current_end], current_start..) |char, idx| {
                if(char == ';') {
                    buffer.insertSlice(allocator, idx + 1, "\n}") catch return Error.FileWriteError;
                    err = false;
                    break;
                }
            }

            if(err) return Error.FunctionNotFound;

            current_end += 2;
            current_start += 2;
        }

        buffer.insert(allocator, current_start, '\n') catch return Error.FileWriteError;
        buffer.insertSlice(allocator, current_start, data) catch return Error.FileWriteError;

        current_end += inserted_len;
        current_start += inserted_len + 7; //7 is the length of "return " and "return;"

        if(current_start >= current_end) break;

        win = getNextReturn(.{ .start = current_start, .end = current_end }, buffer);
    }

    //add data at the end of the function in case of no return in void function
    buffer.insertSlice(allocator, current_end - 1, "\n") catch return Error.FileWriteError;
    buffer.insertSlice(allocator, current_end - 1, data) catch return Error.FileWriteError;
}

fn expandData(data: []const u8, definitions: *std.array_hash_map.String([]const u8), allocator: std.mem.Allocator) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);

    var i: usize = 0;
    while(i < data.len) : (i += 1) {
        switch (data[i]) {
            '@' => {
                if(data.len > i + 2 and data[i + 1] == '{') {
                    var idx = i + 2;
                    while(idx < data.len) : (idx += 1) {
                        if(data[idx] == '}') {
                            const macro_value = definitions.get(data[i + 2..idx]);
                            if(macro_value) |val| {
                                out.appendSlice(allocator, val) catch return Error.OutOfMemory;
                            } else {
                                return Error.InvalidDefinition;
                            }
                            i = idx;
                            break;
                        }
                    } else {
                        return Error.SyntaxError;
                    }
                } else {
                    out.append(allocator, data[i]) catch return Error.OutOfMemory;
                }
            },

            else => {
                out.append(allocator, data[i]) catch return Error.OutOfMemory;
            }
        }
    }

    return allocator.dupe(u8, out.items) catch return Error.OutOfMemory;
}