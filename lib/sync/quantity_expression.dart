import 'dart:math' as math;

/// Evaluates an inventory quantity expression such as "12", "3*4+2" or
/// "2,5*(4-1)". Same grammar as the server (App\Services\QuantityExpression):
/// numbers with a decimal point or comma, + - * / ^, parentheses, unary
/// minus. No variables, no functions.
///
/// Returns null for anything that is not a finite number, so an invalid
/// expression can never be saved as a misleading quantity such as 0.
double? evaluateQuantity(String? expression) {
  if (expression == null) return null;
  final expr = expression.trim();
  if (expr.isEmpty || expr.length > 255) return null;
  final p = _Parser(expr.replaceAll(' ', ''));
  try {
    final v = p.sum();
    if (p.i != p.s.length) return null;
    return v.isFinite ? v : null;
  } on FormatException {
    return null;
  }
}

class _Parser {
  _Parser(this.s);

  final String s;
  int i = 0;

  static final RegExp _number = RegExp(r'\d+(?:[.,]\d*)?|[.,]\d+');

  String get _peek => i < s.length ? s[i] : '';

  double sum() {
    var v = product();
    while (_peek == '+' || _peek == '-') {
      final op = s[i++];
      final r = product();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  double product() {
    var v = power();
    while (_peek == '*' || _peek == '/') {
      final op = s[i++];
      final r = power();
      if (op == '/') {
        if (r == 0) throw const FormatException('division by zero');
        v /= r;
      } else {
        v *= r;
      }
    }
    return v;
  }

  double power() {
    final base = unary();
    if (_peek == '^') {
      i++;
      return _pow(base, power()); // right-associative
    }
    return base;
  }

  double unary() {
    if (_peek == '-') {
      i++;
      return -unary();
    }
    if (_peek == '+') {
      i++;
      return unary();
    }
    return atom();
  }

  double atom() {
    if (_peek == '(') {
      i++;
      final v = sum();
      if (_peek != ')') throw const FormatException('missing )');
      i++;
      return v;
    }
    final m = _number.matchAsPrefix(s, i);
    if (m == null) throw const FormatException('number expected');
    i = m.end;
    return double.parse(m.group(0)!.replaceAll(',', '.'));
  }

  static double _pow(double b, double e) => math.pow(b, e).toDouble();
}
