const std = @import("std");
const common = @import("../root.zig");
const scriptedit = @import("../parser/scriptedit.zig");
const lexer = @import("../lexer/lexer.zig");
const definition = @import("definition.zig");

const Token = lexer.Token;
const Tag = Token.Tag;

const Error = common.Error;

const ScriptEdit = scriptedit.ScriptEdit;

pub fn streamEdits(file: []const u8, data: []const u8, defines: *std.array_hash_map.String([]const u8), queue: *std.Io.Queue(*ScriptEdit), queue_size: *std.atomic.Value(u8), allocator: std.mem.Allocator, io: std.Io) Error!void {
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

    var conditional_depth: i32 = 0;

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
            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@import" => {
            if (!script_file_is_opened) return Error.SyntaxError;

            var next = lex.next();
            if (next.tag != .text) return Error.SyntaxError;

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

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@patch" => {
            if (!script_file_is_opened) return Error.SyntaxError;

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

            if (edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if (edit.target.identifier.len > 0) {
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
            errdefer if (edit.target.target.?.identifier.len > 0) {
                allocator.free(edit.target.target.?.identifier);
            };

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while (next.tag != .eof) : (next = lex.next()) {
                if (next.tag == .@"kw_@end") break;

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

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@prepatch", .@"kw_@postpatch" => {
            if (!script_file_is_opened) return Error.SyntaxError;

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

            if (edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if (edit.target.identifier.len > 0) {
                allocator.free(edit.target.identifier);
            };

            const subtarget = allocator.create(scriptedit.Target) catch return Error.OutOfMemory;
            errdefer allocator.destroy(subtarget);
            subtarget.* = .{
                .scope = if (token.tag == .@"kw_@prepatch") .PREFUNCTION else .POSTFUNCTION,
            };

            edit.target.target = subtarget;

            next = lex.next();
            edit.target.target.?.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            errdefer if (edit.target.target.?.identifier.len > 0) {
                allocator.free(edit.target.target.?.identifier);
            };

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while (next.tag != .eof) : (next = lex.next()) {
                if (next.tag == .@"kw_@end") break;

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

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@add" => {
            if (!script_file_is_opened) return Error.SyntaxError;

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

            if (edit.target.scope == .CLASS) { //get class identifier
                edit.target.identifier = allocator.dupe(u8, next.lexeme) catch return Error.OutOfMemory;
            }
            errdefer if (edit.target.identifier.len > 0) {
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

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line

            while (next.tag != .eof) : (next = lex.next()) {
                if (next.tag == .@"kw_@end") break;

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

            while (next.tag != .newline and next.tag != .eof) next = lex.next(); //skip to next line
        },

        .@"kw_@ifdef", .@"kw_@ifndef" => {
            conditional_depth += 1;

            cond: while(true) {
                const negate = (token.tag == .@"kw_@ifndef" or token.tag == .@"kw_@elifndef");
                const condition_tkn = lex.next();

                if(condition_tkn.tag != .text) return Error.SyntaxError;

                const condition = condition_tkn.lexeme;
                
                var success = (defines.contains(condition));
                if(negate) success = !success;

                if(success) {
                    break :cond;
                } else {
                    const target = conditional_depth - 1;
                    token = lex.next();

                    while (token.tag != .eof) : (token = lex.next()) switch (token.tag) {
                        .@"kw_@ifdef", .@"kw_@ifndef" => {
                            conditional_depth += 1;
                        },

                        .@"kw_@endif" => {
                            conditional_depth -= 1;
                            if (conditional_depth == -1) return Error.SyntaxError;
                            if(conditional_depth == target) break :cond;
                        },

                        .@"kw_@else" => {
                            if(conditional_depth == target + 1) break :cond;
                        },

                        .@"kw_@elifdef", .@"kw_@elifndef" => {
                            if(conditional_depth == target + 1) continue :cond;
                        },

                        else => {}, //ignore everything else
                    } else return Error.SyntaxError;
                }
            }
        },

        //skip to @endif since we only run into these here if the initial condition was true.
        .@"kw_@elifdef", .@"kw_@elifndef", .@"kw_@else" => {
            const target = conditional_depth - 1;
            while (token.tag != .eof) : (token = lex.next()) switch (token.tag) {
                .@"kw_@ifdef", .@"kw_@ifndef" => {
                    conditional_depth += 1;
                },

                .@"kw_@endif" => {
                    conditional_depth -= 1;
                    if (conditional_depth == -1) return Error.SyntaxError;
                    if(conditional_depth == target) break;
                },

                else => {}, //ignore everything else
            } else return Error.SyntaxError;
        },

        .@"kw_@endif" => {
            conditional_depth -= 1;
            if(conditional_depth == -1) return Error.SyntaxError;
        },

        //skip to next line since the declaration pass already has resolved it
        .@"kw_@define" => {
            var next = lex.next();
            while (next.tag != .newline and next.tag != .eof) next = lex.next();
        },

        .text => {
            while (token.tag != .eof) : (token = lex.next()) {
                if (tagIsFunctional(token.tag)) {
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
            if (override_edit.data.len != 0) {
                const new_data = allocator.print("{s}\n", .{override_edit.data}) catch return Error.OutOfMemory;
                errdefer allocator.free(new_data);

                allocator.free(override_edit.data);
                override_edit.data = new_data;
            }
        },

        else => { //treat non-directive tokens as text
            const new_data = allocator.print("{s}{s} ", .{ override_edit.data, token.lexeme }) catch return Error.OutOfMemory;
            errdefer allocator.free(new_data);

            allocator.free(override_edit.data);
            override_edit.data = new_data;
        },
    };

    if(conditional_depth != 0) return Error.SyntaxError; // too few or too many @endif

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

pub fn scanDefines(data: []const u8, define_lock: *std.Io.RwLock, pending_conditionals: *std.ArrayList(*definition.Conditional), arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io) Error!void {
    var lex = lexer.Lexer.init(data, gpa);

    var local_conditionals: std.ArrayList(*definition.Conditional) = .empty;
    defer local_conditionals.deinit(gpa);

    var token = lex.next();
    while (token.tag != .eof) : (token = lex.next()) switch (token.tag) {
        .@"kw_@define" => {
            const def = try parseDefine(&lex, arena);
            const cond = try buildConditional(def, define_lock, arena, io);

            local_conditionals.append(gpa, cond) catch return Error.OutOfMemory;
        },

        .@"kw_@ifdef", .@"kw_@ifndef" => {
            const cond_type: definition.Condition = if (token.tag == .@"kw_@ifdef") .def else .ndef;
            const node = try parseConditional(&lex, cond_type, define_lock, gpa, arena, io);
            
            local_conditionals.append(gpa, node) catch return Error.OutOfMemory;
        },

        .@"kw_@elifdef", .@"kw_@elifndef", .@"kw_@else", .@"kw_@endif" => {
            return Error.SyntaxError;
        },

        else => {
            continue;
        },
    };

    if (local_conditionals.items.len > 0) {
        define_lock.lockUncancelable(io);
        defer define_lock.unlock(io);

        pending_conditionals.appendSlice(gpa, local_conditionals.items) catch return Error.OutOfMemory;
    }
}

pub fn tagIsFunctional(tag: Tag) bool {
    return switch (tag) {
        .@"kw_@open",
        .@"kw_@import",
        .@"kw_@patch",
        .@"kw_@add",
        .@"kw_@end",
        .@"kw_@define",
        .@"kw_@ifndef",
        .@"kw_@elifdef",
        .@"kw_@elifndef",
        .@"kw_@ifdef",
        .@"kw_@else",
        .@"kw_@endif",
        .@"kw_@postpatch",
        .@"kw_@prepatch" 
            => true,

        else => false,
    };
}

fn parseDefine(lex: *lexer.Lexer, arena: std.mem.Allocator) Error!definition.Definition {
    const name_tkn = lex.next();
    if (name_tkn.tag != .text) return Error.SyntaxError;
    const name = name_tkn.lexeme;

    var next = lex.next();
    var value: []const u8 = "";
    switch (next.tag) {
        .text => {
            //hacky out to wazoo lol
            const start = next.lexeme.ptr;
            var prev = next;
            while(next.tag == .text) : (next = lex.next()) {
                prev = next;
            }
            if(next.tag != .newline and next.tag != .eof) return Error.SyntaxError;
            value.ptr = start;
            value.len = @intFromPtr(prev.lexeme.ptr) - @intFromPtr(start) + prev.lexeme.len;
        },
        .newline, .eof => {}, //ignore
        else => return Error.SyntaxError, // @define <name> <value?> should end in newline
    }

    return .{
        .name = arena.dupe(u8, name) catch return Error.OutOfMemory,
        .value = arena.dupe(u8, value) catch return Error.OutOfMemory,
    };
}

fn buildConditional(def: definition.Definition, define_lock: *std.Io.RwLock, arena: std.mem.Allocator, io: std.Io) Error!*definition.Conditional {
    define_lock.lockUncancelable(io);
    defer define_lock.unlock(io);

    const defines = arena.alloc(definition.Definition, 1) catch return Error.OutOfMemory;
    defines[0] = .{
        .name = arena.dupe(u8, def.name) catch return Error.OutOfMemory,
        .value = if (def.value.len > 0) arena.dupe(u8, def.value) catch return Error.OutOfMemory else "",
    };

    const cond = arena.create(definition.Conditional) catch return Error.OutOfMemory;
    cond.* = .{
        .condition = .none,
        .conditionValue = "",
        .defines = defines,
        .nested = &.{},
        .elif = null,
    };
    return cond;
}

fn parseConditional(lex: *lexer.Lexer, initial_condition: definition.Condition, define_lock: *std.Io.RwLock, gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io) Error!*definition.Conditional {
    var head: ?*definition.Conditional = null;
    var tail: ?*definition.Conditional = null;

    var cur_condition: definition.Condition = initial_condition;

    while (true) {
        const value = if (cur_condition != .none) blk: {
            const val_tok = lex.next();
            if (val_tok.tag != .text) return Error.SyntaxError;
            break :blk val_tok.lexeme;
        } else "";

        var defines_list: std.ArrayList(definition.Definition) = .empty;
        defer defines_list.deinit(gpa);

        var nested_list: std.ArrayList(definition.Conditional) = .empty;
        defer nested_list.deinit(gpa);

        var term_tag: @TypeOf(lex.next().tag) = .eof;
        while (true) {
            const tok = lex.next();
            switch (tok.tag) {
                .@"kw_@define" => {
                    const def = try parseDefine(lex, arena);
                    defines_list.append(gpa, def) catch return Error.OutOfMemory;
                },
                .@"kw_@ifdef", .@"kw_@ifndef" => {
                    const nested_cond: definition.Condition = if (tok.tag == .@"kw_@ifdef") .def else .ndef;
                    const child = try parseConditional(lex, nested_cond, define_lock, gpa, arena, io);
                    nested_list.append(gpa, child.*) catch return Error.OutOfMemory;
                },
                .@"kw_@elifdef", .@"kw_@elifndef", .@"kw_@else", .@"kw_@endif" => {
                    term_tag = tok.tag;
                    break;
                },
                .eof => return Error.SyntaxError,
                else => continue,
            }
        }

        // dupe finalized branch onto the arena
        const branch = blk: {
            define_lock.lockUncancelable(io);
            defer define_lock.unlock(io);

            const duped_val = if (value.len > 0)
                arena.dupe(u8, value) catch return Error.OutOfMemory
            else
                "";

            const defines_slice = arena.alloc(definition.Definition, defines_list.items.len) catch return Error.OutOfMemory;
            for (defines_list.items, 0..) |d, i| {
                defines_slice[i] = .{
                    .name = arena.dupe(u8, d.name) catch return Error.OutOfMemory,
                    .value = if (d.value.len > 0) arena.dupe(u8, d.value) catch return Error.OutOfMemory else "",
                };
            }

            const nested_slice: []definition.Conditional = if (nested_list.items.len > 0)
                arena.dupe(definition.Conditional, nested_list.items) catch return Error.OutOfMemory
            else
                &.{};

            const node = arena.create(definition.Conditional) catch return Error.OutOfMemory;
            node.* = .{
                .condition = cur_condition,
                .conditionValue = duped_val,
                .defines = defines_slice,
                .nested = nested_slice,
                .elif = null,
            };
            break :blk node;
        };

        if (head == null) {
            head = branch;
        } else {
            tail.?.elif = branch;
        }
        tail = branch;

        switch (term_tag) {
            .@"kw_@elifdef" => cur_condition = .def,
            .@"kw_@elifndef" => cur_condition = .ndef,
            .@"kw_@else" => cur_condition = .none,
            .@"kw_@endif" => break,
            else => return Error.SyntaxError,
        }
    }

    return head.?;
}
