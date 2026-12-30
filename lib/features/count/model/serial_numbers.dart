/// How Odoo counts serial numbers up from the first, written out so the form can
/// show what a quantity will make before it is saved.
///
/// This is `stock.lot.generate_lot_names` (the same rule on 16 to 20): the last
/// number in the name goes up and keeps its zeros, and a name with no number gets
/// a `0` and is counted from that. It is used **only for what the form shows** —
/// the serial numbers themselves are always the ones Odoo counts when the line is
/// saved, so a difference in a corner case can show a different name on screen but
/// never make a different one.
abstract final class SerialNumbers {
  /// [count] serial numbers counted up from [first].
  static List<String> countUp(String first, int count) {
    final numbers = RegExp(r'\d+').allMatches(first).toList();
    if (numbers.isEmpty) return countUp('${first}0', count);

    // The series is based on the last number found, which may also appear earlier
    // in the name (`BAV023B00001S00001`): everything before its last appearance is
    // the prefix, and what follows is the suffix.
    final initial = numbers.last.group(0)!;
    final parts = first.split(initial);
    final prefix = parts.sublist(0, parts.length - 1).join(initial);
    final suffix = parts.last;
    final start = BigInt.parse(initial);

    return [
      for (var i = 0; i < count; i++)
        '$prefix${(start + BigInt.from(i)).toString().padLeft(initial.length, '0')}$suffix',
    ];
  }
}
