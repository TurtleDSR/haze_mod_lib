const std = @import("std");
const lexertree = @import("lexertree.zig");

pub const tree = lexertree.tree;

pub const Error = error{
    UnknownKeyword,
    OutOfMemory,
};

pub const Token = struct {
    pub const Tag = enum {
        //keywords
        @"kw_@open",
        @"kw_@import",
        @"kw_@patch",
        @"kw_@prepatch",
        @"kw_@postpatch",
        @"kw_@add",
        @"kw_@end",

        kw_global,
        kw_auto,
        kw_class,
        kw_function,
        kw_property,
        kw_enum,

        //misc
        newline, //newline character
        text, //can either be angelscript or plain text, implied by context.
        invalid, //no-op, used as a default value for the token struct.
        eof, //end of file
    };

    tag: Tag = .invalid,
    lexeme: []const u8 = "",
};

pub const Lexer = struct {
    source: []const u8,
    index: usize,
    allocator: std.mem.Allocator,

    pub fn init(source: []const u8, allocator: std.mem.Allocator) Lexer {
        return Lexer{
            .source = source,
            .index = 0,
            .allocator = allocator,
        };
    }

    pub fn next(self: *Lexer) Token {
        if(self.skip()) return Token{ .tag = .newline, .lexeme = "\n" };
        
        const start = self.index;

        if (self.index >= self.source.len) {
            //end of file token
            return Token{ .tag = .eof, .lexeme = self.source[self.source.len..self.source.len] };
        }

        while (self.index < self.source.len and isIdentifierValid(self.source[self.index])) {
            self.advance();
        }
        const lexeme = self.source[start..self.index];
        const tag = tree.getKeyword(lexeme) catch {
            //text if lexeme is not valid keyword
            return Token{ .tag = .text, .lexeme = lexeme };
        };

        defer self.advance();
        return Token{ .tag = tag, .lexeme = lexeme };
    }

    /// Sets lexer position to that of the provided `tkn`.
    pub fn goto(self: *Lexer, tkn: Token) void {
        self.index = (tkn.lexeme.ptr - self.source.ptr) / @sizeOf(u8);

        _ = self.next(); //skip next since it will return tkn
    }

    fn advance(self: *Lexer) void {
        if (self.index < self.source.len) {
            self.index += 1;
        }
    }

    /// Skip whitespace and comments.
    /// Returns true if newline token should be inserted
    fn skip(self: *Lexer) bool {
        var newline = false;

        while (self.index < self.source.len) {
            const c = self.source[self.index];
            switch (c) {
                ' ', '\t', '\r' => {
                    self.advance();
                },

                '\n' => {
                    self.advance();
                    newline = true;
                },

                '@' => {
                    if (self.source[self.index + 1] == '/' and self.source[self.index + 2] == '/') {
                        while (self.index < self.source.len and self.source[self.index] != '\n') {
                            self.advance();
                        }
                        if (self.index < self.source.len) {
                            self.advance();
                            newline = true;
                        }
                    }
                    break;
                },

                '/' => {
                    if (self.source[self.index + 1] == '/') {
                        while (self.index < self.source.len and self.source[self.index] != '\n') {
                            self.advance();
                        }
                        if (self.index < self.source.len) {
                            self.advance();
                            newline = true;
                        }
                    }
                    break;
                },
                else => break,
            }
        }

        return newline;
    }
};

inline fn isIdentifierValid(char: u8) bool {
    return (char != '\n' and char != '\r' and char != ' ' and char != '\t');
}