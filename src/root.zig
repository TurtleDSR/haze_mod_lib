pub const modlib = @import("handle/modlib.zig");
pub const mod = @import("handle/mod.zig");
pub const lexer = @import("lexer/lexer.zig");
pub const parser = @import("parser/parser.zig");

pub const ModLib = modlib.ModLib;
pub const Mod = mod.Mod;

pub const Error = error{
    Success, //should never be returned

    FileNotFound,
    FileOpenFailure,
    FileReadError,
    FileWriteError,

    OutOfMemory,
    ThreadingError,

    SyntaxError,
    MissingDependency,

    ClassNotFound,
    FunctionNotFound,
    PropertyNotFound,
    EnumNotFound,

    PropertiesOpenError,
    PropertiesReadError,
    PropertiesParseError,

    InvalidDefinition,
    DuplicateDefinition,
    DuplicateModID,

    UnknownError,
};

pub const ModFormat = enum {
    HAZEMOD,
    ZIP,
};