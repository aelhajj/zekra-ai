import 'dart:math' as math;

/// L2-normalize a vector.
List<double> l2Normalize(List<double> vector) {
  var norm = 0.0;
  for (final v in vector) {
    norm += v * v;
  }
  norm = math.sqrt(norm);
  if (norm == 0) return vector;
  return [for (final v in vector) v / norm];
}

/// Dot product of two vectors (cosine similarity when both are L2-normalized).
double dot(List<double> a, List<double> b) {
  var result = 0.0;
  for (var i = 0; i < a.length; i++) {
    result += a[i] * b[i];
  }
  return result;
}
