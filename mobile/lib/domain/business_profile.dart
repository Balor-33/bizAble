class BusinessProfile {
  const BusinessProfile({
    required this.name,
    required this.ownerName,
    required this.location,
    this.currencySymbol = 'रु',
    this.isSample = false,
  });

  /// Business name, e.g. "Sarita Handicrafts".
  final String name;

  /// Owner's full name, e.g. "Sarita Adhikari".
  final String ownerName;

  final String location;
  final String currencySymbol;

  /// The guest's sample business.
  final bool isSample;

  String get firstName => ownerName.trim().split(RegExp(r'\s+')).first;

  String get initials {
    final parts = ownerName.trim().split(RegExp(r'\s+'));
    return parts.take(2).map((part) => part[0].toUpperCase()).join();
  }
}
