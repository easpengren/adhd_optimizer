/// Rough buffer so “open calendar time” is not treated as 100% available for work.
/// Brains need rest; schedules vary—this stays a heuristic, not medical advice.
const int kDefaultReservedRestMinutesPerDay = 90;

/// Minutes that might still feel workable for tasks after a rest buffer (floored at 0).
int usableMinutesAfterRest(
  int freeMinutes, {
  int reservedRestMinutes = kDefaultReservedRestMinutesPerDay,
}) {
  if (freeMinutes <= 0) {
    return 0;
  }
  final int u = freeMinutes - reservedRestMinutes;
  return u < 0 ? 0 : u;
}

/// Like [usableMinutesAfterRest], then subtracts round-trip commute when [applyCommute] is true.
int usableMinutesAfterRestCommute(
  int freeMinutes, {
  int reservedRestMinutes = kDefaultReservedRestMinutesPerDay,
  int commuteRoundTripMinutes = 0,
  bool applyCommute = false,
}) {
  int u = usableMinutesAfterRest(
    freeMinutes,
    reservedRestMinutes: reservedRestMinutes,
  );
  if (applyCommute && commuteRoundTripMinutes > 0) {
    final int next = u - commuteRoundTripMinutes;
    u = next < 0 ? 0 : next;
  }
  return u;
}
