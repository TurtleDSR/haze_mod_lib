pub const Condition = enum {
    def,
    ndef,
    none,
};

pub const Definition = struct {
    name: []const u8,
    value: []const u8,
};

pub const Conditional = struct {
    condition: Condition,
    conditionValue: []const u8,
    defines: []Definition,
    nested: []Conditional,
    elif: ?*Conditional, 
};