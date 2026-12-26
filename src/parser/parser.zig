const std = @import("std");
const common = @import("../root.zig");
const scriptedit = @import("../parser/scriptedit.zig");
const lexer = @import("../lexer/lexer.zig");

const Token = lexer.Token;
const Tag = Token.Tag;

const Error = common.Error;

const ScriptEdit = scriptedit.ScriptEdit;

pub fn streamEdits(file: []const u8, data: []const u8, queue: *std.Io.Queue(*ScriptEdit), queue_size: *std.atomic.Value(u8), allocator: std.mem.Allocator, io: std.Io) Error!void {
    var lex: lexer.Lexer = .init(data, allocator);

    var opened_script_file: []const u8 = "";
    defer if (opened_script_file.len > 0) allocator.free(opened_script_file);

    var script_file_is_opened = false;


    var override_edit: ScriptEdit = .{ //edit queued to replace/add current .as file
        .file = allocator.dupe(u8, file) catch return Error.OutOfMemory,
        .operation = .REPLACE,
        .target = .{ .scope = .GLOBAL },
    };

    errdefer override_edit.deinit(allocator);

    var token = lex.next();
    while (token.tag != .eof) : (token = lex.next()) switch (token.tag) {
        .@"kw_@open" => {
            token = lex.next();

            if (token.tag != Tag.text) return Error.SyntaxError;
            const new_script_file = allocator.dupe(u8, token.lexeme) catch return Error.OutOfMemory;
            errdefer allocator.free(new_script_file);

            if (opened_script_file.len > 0) {
                allocator.free(opened_script_file);
            }
            opened_script_file = new_script_file;
            script_file_is_opened = true;
            
            var next = lex.next();
            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@import" => {
            if(!script_file_is_opened) return Error.SyntaxError;

            var next = lex.next();
            if(next.tag != .text) return Error.SyntaxError;

            const import_statement = allocator.print("import {s};\n", .{next.lexeme}) catch return Error.OutOfMemory;
            errdefer allocator.free(import_statement);

            var edit: ScriptEdit = .{
                .operation = .ADD,
                .target = .{
                    .scope = .IMPORT,
                },
            };
            edit.file = allocator.dupe(u8, opened_script_file) catch return Error.OutOfMemory;
            errdefer allocator.free(edit.file);

            edit.data = import_statement;

            const submit_edit = allocator.create(ScriptEdit) catch return Error.OutOfMemory;
            errdefer {
                submit_edit.deinit(allocator);
                allocator.destroy(submit_edit);
            }
            submit_edit.* = edit;

            queue.putOne(io, submit_edit) catch return Error.ThreadingError;
            _ = queue_size.fetchAdd(1, .release);

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@patch" => {
            if(!script_file_is_opened) return Error.SyntaxError;
            
            var next = lex.next();
            var edit: ScriptEdit = .{
                .operation = .REPLACE,
                .target = .{},
            };

            edit.file = allocator.dupe(u8, opened_script_file) catch return Error.OutOfMemory;
            errdefer allocator.free(edit.file);

            edit.target.scope = switch (next.tag) {
                .kw_global => .GLOBAL,
                .kw_auto => .AUTO,
                .text => .CLASS,

                else => return Error.SyntaxError,
            };

            if(edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if(edit.target.identifier.len > 0) {
                allocator.free(edit.target.identifier);
            };

            const subtarget = allocator.create(scriptedit.Target) catch return Error.OutOfMemory;
            errdefer allocator.destroy(subtarget);
            subtarget.* = .{};

            edit.target.target = subtarget;

            next = lex.next();
            edit.target.target.?.scope = switch (next.tag) {
                .kw_function => .FUNCTION,
                .kw_property => .PROPERTY,
                .kw_enum => .ENUM,
                .kw_class => .CLASS,

                else => return Error.SyntaxError,
            };

            next = lex.next();
            edit.target.target.?.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            errdefer if(edit.target.target.?.identifier.len > 0) {
                allocator.free(edit.target.target.?.identifier);
            };

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while(next.tag != .eof) : (next = lex.next()) {
                if(next.tag == .@"kw_@end") break;

                const new_data = allocator.print("{s}{s} ", .{ edit.data, next.lexeme }) catch return Error.OutOfMemory;
                errdefer allocator.free(new_data);
                allocator.free(edit.data);

                edit.data = new_data;
            } else {
                return Error.SyntaxError;
            }

            const submit_edit = allocator.create(ScriptEdit) catch return Error.OutOfMemory;
            errdefer {
                submit_edit.deinit(allocator);
                allocator.destroy(submit_edit);
            }
            submit_edit.* = edit;

            queue.putOne(io, submit_edit) catch return Error.ThreadingError;
            _ = queue_size.fetchAdd(1, .release);

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@prepatch", .@"kw_@postpatch" => {
            if(!script_file_is_opened) return Error.SyntaxError;
            
            var next = lex.next();
            var edit: ScriptEdit = .{
                .operation = .ADD,
                .target = .{},
            };

            edit.file = allocator.dupe(u8, opened_script_file) catch return Error.OutOfMemory;
            errdefer allocator.free(edit.file);

            edit.target.scope = switch (next.tag) {
                .kw_global => .GLOBAL,
                .kw_auto => .AUTO,
                .text => .CLASS,

                else => return Error.SyntaxError,
            };

            if(edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if(edit.target.identifier.len > 0) {
                allocator.free(edit.target.identifier);
            };

            const subtarget = allocator.create(scriptedit.Target) catch return Error.OutOfMemory;
            errdefer allocator.destroy(subtarget);
            subtarget.* = .{
                .scope = if(token.tag == .@"kw_@prepatch") .PREFUNCTION else .POSTFUNCTION,
            };

            edit.target.target = subtarget;

            next = lex.next();
            edit.target.target.?.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            errdefer if(edit.target.target.?.identifier.len > 0) {
                allocator.free(edit.target.target.?.identifier);
            };

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while(next.tag != .eof) : (next = lex.next()) {
                if(next.tag == .@"kw_@end") break;

                const new_data = allocator.print("{s}{s} ", .{ edit.data, next.lexeme }) catch return Error.OutOfMemory;
                errdefer allocator.free(new_data);
                allocator.free(edit.data);

                edit.data = new_data;
            } else {
                return Error.SyntaxError;
            }

            const submit_edit = allocator.create(ScriptEdit) catch return Error.OutOfMemory;
            errdefer {
                submit_edit.deinit(allocator);
                allocator.destroy(submit_edit);
            }
            submit_edit.* = edit;

            queue.putOne(io, submit_edit) catch return Error.ThreadingError;
            _ = queue_size.fetchAdd(1, .release);

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@add" => {
            if(!script_file_is_opened) return Error.SyntaxError;
            
            var next = lex.next();
            var edit: ScriptEdit = .{
                .operation = .ADD,
                .target = .{},
            };

            edit.file = allocator.dupe(u8, opened_script_file) catch return Error.OutOfMemory;
            errdefer allocator.free(edit.file);

            edit.target.scope = switch (next.tag) {
                .kw_global => .GLOBAL,
                .kw_auto => .AUTO,
                .text => .CLASS,

                else => return Error.SyntaxError,
            };

            if(edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if(edit.target.identifier.len > 0) {
                allocator.free(edit.target.identifier);
            };

            const subtarget = allocator.create(scriptedit.Target) catch return Error.OutOfMemory;
            errdefer allocator.destroy(subtarget);
            subtarget.* = .{};

            edit.target.target = subtarget;

            next = lex.next();
            edit.target.target.?.scope = switch (next.tag) {
                .kw_function => .FUNCTION,
                .kw_property => .PROPERTY,
                .kw_enum => .ENUM,
                .kw_class => .CLASS,

                else => return Error.SyntaxError,
            };

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while(next.tag != .eof) : (next = lex.next()) {
                if(next.tag == .@"kw_@end") break;

                const new_data = allocator.print("{s}{s} ", .{ edit.data, next.lexeme }) catch return Error.OutOfMemory;
                errdefer allocator.free(new_data);
                allocator.free(edit.data);

                edit.data = new_data;
            } else {
                return Error.SyntaxError;
            }

            const submit_edit = allocator.create(ScriptEdit) catch return Error.OutOfMemory;
            errdefer {
                submit_edit.deinit(allocator);
                allocator.destroy(submit_edit);
            }
            submit_edit.* = edit;

            queue.putOne(io, submit_edit) catch return Error.ThreadingError;
            _ = queue_size.fetchAdd(1, .release);

            while(next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .text => {
            while(token.tag != .eof) : (token = lex.next()) {
                if(tagIsFunctional(token.tag)) {
                    lex.index -= token.lexeme.len; //retry this token
                    break;
                }
                const new_data = allocator.print("{s}{s} ", .{ override_edit.data, token.lexeme }) catch return Error.OutOfMemory;
                errdefer allocator.free(new_data);

                allocator.free(override_edit.data);
                override_edit.data = new_data;
            }
        },

        .newline => {
            const new_data = allocator.print("{s}\n", .{ override_edit.data }) catch return Error.OutOfMemory;
            errdefer allocator.free(new_data);

            allocator.free(override_edit.data);
            override_edit.data = new_data;
        },

        else => { //treat non-directive tokens as text
            const new_data = allocator.print("{s}{s} ", .{ override_edit.data, token.lexeme }) catch return Error.OutOfMemory;
            errdefer allocator.free(new_data);

            allocator.free(override_edit.data);
            override_edit.data = new_data;
        }
    };

    //push remaining override edit
    if (override_edit.data.len != 0) {
        const edit_ptr = allocator.create(ScriptEdit) catch {
            override_edit.deinit(allocator);
            return Error.OutOfMemory;
        };
        edit_ptr.* = override_edit;

        queue.putOne(io, edit_ptr) catch {
            edit_ptr.deinit(allocator);
            allocator.destroy(edit_ptr);
            return Error.ThreadingError;
        };
        _ = queue_size.fetchAdd(1, .release);
    } else {
        override_edit.deinit(allocator);
    }
}

pub fn tagIsFunctional(tag: Tag) bool {
    return switch (tag) {
        .@"kw_@open" => true,
        .@"kw_@import" => true,
        .@"kw_@patch" => true,
        .@"kw_@add" => true,
        .@"kw_@end" => true,

        else => false,
    };
}
