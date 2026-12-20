/// Cosa lascia partire le automazioni pianificate, letto una volta e passato
/// a chi deve dirlo: la scheda, il riepilogo dell'editor, il banner della
/// pagina e lo scheduler.
///
/// Tre interruttori indipendenti, tutti vincolanti: l'area accesa
/// (`kAutomationsEnabled`), un'autonomia che ammetta il lavoro pianificato
/// (non «Solo su richiesta») e l'interruttore generale `automationEnabled`
/// delle impostazioni. Dart puro, così lo stato di un'automazione si prova
/// senza provider.
class AutomationGate {
  final bool featureEnabled;
  final bool autonomyAllows;
  final bool switchOn;

  const AutomationGate({
    required this.featureEnabled,
    required this.autonomyAllows,
    required this.switchOn,
  });

  /// Tutto aperto: il caso dei test che non parlano di blocchi.
  static const open = AutomationGate(
    featureEnabled: true,
    autonomyAllows: true,
    switchOn: true,
  );

  bool get allowsScheduledWork => featureEnabled && autonomyAllows && switchOn;

  @override
  bool operator ==(Object other) =>
      other is AutomationGate &&
      other.featureEnabled == featureEnabled &&
      other.autonomyAllows == autonomyAllows &&
      other.switchOn == switchOn;

  @override
  int get hashCode => Object.hash(featureEnabled, autonomyAllows, switchOn);
}
