import 'dart:math' as math;

List<double> l2Normalize(List<double> vector) {
  var norm = 0.0;
  for (final v in vector) {
    norm += v * v;
  }
  norm = math.sqrt(norm);
  if (norm == 0) return vector;
  return [for (final v in vector) v / norm];
}

double dot(List<double> a, List<double> b) {
  var result = 0.0;
  for (var i = 0; i < a.length; i++) {
    result += a[i] * b[i];
  }
  return result;
}
