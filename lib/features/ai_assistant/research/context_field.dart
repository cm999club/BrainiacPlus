/// The project fields a proposal can change. Rules, description, plan,
/// skills and the identity (name, logo, palette) are the user's own words
/// about the project: they only change when the user accepts a proposal,
/// never behind their back. The memory is the agent's too (`remember`
/// appends to it), but rewriting it — facts merged, corrected or dropped —
/// goes through a proposal like the rest.
enum ContextField { rules, description, plan, skill, identity, memory }

extension ContextFieldX on ContextField {
  /// The name stored in a proposal file and used by the agent tool.
  String get wire => switch (this) {
    ContextField.rules => 'rules',
    ContextField.description => 'description',
    ContextField.plan => 'plan',
    ContextField.skill => 'skill',
    ContextField.identity => 'identity',
    ContextField.memory => 'memory',
  };

  /// The name shown to the user.
  String get label => switch (this) {
    ContextField.rules => 'Regole',
    ContextField.description => 'Descrizione',
    ContextField.plan => 'Piano',
    ContextField.skill => 'Skill',
    ContextField.identity => 'Identità',
    ContextField.memory => 'Memoria',
  };
}

/// The field with that [wire] name, or null when there is none.
ContextField? contextFieldFromWire(String? s) {
  for (final f in ContextField.values) {
    if (f.wire == s) return f;
  }
  return null;
}
