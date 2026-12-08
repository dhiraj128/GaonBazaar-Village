import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Canonical Indian Net Banking directory supporting Razorpay codes and user search aliases.
const List<Map<String, String>> kSupportedNetbankingBanks = [
  {'code': 'SBIN', 'name': 'State Bank of India (SBI)', 'aliases': 'sbi state bank'},
  {'code': 'HDFC', 'name': 'HDFC Bank', 'aliases': 'hdfc housing'},
  {'code': 'ICIC', 'name': 'ICICI Bank', 'aliases': 'icici'},
  {'code': 'UTIB', 'name': 'Axis Bank', 'aliases': 'axis uti'},
  {'code': 'KKBK', 'name': 'Kotak Mahindra Bank', 'aliases': 'kotak mahindra'},
  {'code': 'BARB_R', 'name': 'Bank of Baroda', 'aliases': 'bob baroda barb'},
  {'code': 'PUNB_R', 'name': 'Punjab National Bank (PNB)', 'aliases': 'pnb punjab national punb'},
  {'code': 'CNRB', 'name': 'Canara Bank', 'aliases': 'canara'},
  {'code': 'UBIN', 'name': 'Union Bank of India', 'aliases': 'union bank'},
  {'code': 'IDIB', 'name': 'Indian Bank', 'aliases': 'indian bank'},
  {'code': 'YESB', 'name': 'Yes Bank', 'aliases': 'yes bank'},
  {'code': 'INDB', 'name': 'IndusInd Bank', 'aliases': 'indusind'},
  {'code': 'IDFB', 'name': 'IDFC FIRST Bank', 'aliases': 'idfc first'},
  {'code': 'FDRL', 'name': 'Federal Bank', 'aliases': 'federal'},
  {'code': 'IOBA', 'name': 'Indian Overseas Bank', 'aliases': 'iob indian overseas'},
  {'code': 'BKID', 'name': 'Bank of India', 'aliases': 'boi bank of india'},
  {'code': 'CBIN', 'name': 'Central Bank of India', 'aliases': 'cbi central bank'},
  {'code': 'MAHB', 'name': 'Bank of Maharashtra', 'aliases': 'bom mahabank maharashtra'},
  {'code': 'UCBA', 'name': 'UCO Bank', 'aliases': 'uco'},
  {'code': 'PSIB', 'name': 'Punjab & Sind Bank', 'aliases': 'psb punjab sind'},
  {'code': 'BDBL', 'name': 'Bandhan Bank', 'aliases': 'bandhan'},
  {'code': 'KARB', 'name': 'Karnataka Bank', 'aliases': 'karnataka'},
  {'code': 'SIBL', 'name': 'South Indian Bank', 'aliases': 'sib south indian'},
  {'code': 'RATN', 'name': 'RBL Bank', 'aliases': 'rbl ratnakar'},
  {'code': 'KVBL', 'name': 'Karur Vysya Bank', 'aliases': 'kvb karur vysya'},
  {'code': 'CIUB', 'name': 'City Union Bank', 'aliases': 'cub city union'},
  {'code': 'TMBL', 'name': 'Tamilnad Mercantile Bank', 'aliases': 'tmb tamilnad'},
  {'code': 'JAKA', 'name': 'Jammu & Kashmir Bank', 'aliases': 'jkbank jammu kashmir'},
  {'code': 'IBKL', 'name': 'IDBI Bank', 'aliases': 'idbi industrial development'},
];

/// Merges live backend Razorpay Net Banking banks with canonical catalog, preserving top-bank order.
List<Map<String, String>> mergeSupportedBanks(List<Map<String, String>> apiBanks) {
  final byCode = <String, Map<String, String>>{};
  for (final base in kSupportedNetbankingBanks) {
    final code = (base['code'] ?? '').toUpperCase();
    if (code.isNotEmpty) byCode[code] = Map<String, String>.from(base);
  }
  final ordered = <Map<String, String>>[];
  final seen = <String>{};

  for (final base in kSupportedNetbankingBanks) {
    final code = (base['code'] ?? '').toUpperCase();
    final fromApi = apiBanks.firstWhere(
      (b) => (b['code'] ?? '').toUpperCase() == code,
      orElse: () => const {},
    );
    ordered.add({
      'code': code,
      'name': (fromApi['name']?.isNotEmpty == true) ? fromApi['name']! : base['name']!,
      'aliases': base['aliases'] ?? '',
    });
    seen.add(code);
  }

  for (final b in apiBanks) {
    final code = (b['code'] ?? '').toUpperCase();
    final name = (b['name'] ?? code).trim();
    if (code.isEmpty || seen.contains(code)) continue;
    seen.add(code);
    ordered.add({'code': code, 'name': name, 'aliases': ''});
  }
  return ordered;
}

String bankDisplayName(String? code, [List<Map<String, String>> banks = const []]) {
  if (code == null || code.trim().isEmpty) return '';
  final upper = code.trim().toUpperCase();
  for (final b in banks) {
    if ((b['code'] ?? '').toUpperCase() == upper) {
      return b['name'] ?? upper;
    }
  }
  for (final b in kSupportedNetbankingBanks) {
    if (b['code'] == upper) return b['name']!;
  }
  return upper;
}

/// Crisp vector brand logo for UPI apps (Google Pay, PhonePe, Paytm, BHIM / Standard UPI).
class UpiBrandLogo extends StatelessWidget {
  final String? optionKey;
  final double size;

  const UpiBrandLogo({
    super.key,
    this.optionKey,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) {
    final key = (optionKey ?? '').toUpperCase();
    switch (key) {
      case 'UPI_GPAY':
        return Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(size * 0.24),
            border: Border.all(color: const Color(0xFFDADCE0)),
          ),
          child: CustomPaint(
            painter: _GoogleGLogoPainter(),
          ),
        );
      case 'UPI_PHONEPE':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF5F259F),
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          alignment: Alignment.center,
          child: Text(
            'पे',
            style: TextStyle(
              fontSize: size * 0.50,
              height: 1.0,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
        );
      case 'UPI_PAYTM':
        return Container(
          width: size < 28 ? size * 1.55 : size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(size * 0.24),
            border: Border.all(color: const Color(0xFFD0E6F5)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: RichText(
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: 'Pay',
                              style: TextStyle(
                                fontSize: size * 0.28,
                                fontWeight: FontWeight.w900,
                                color: const Color(0xFF002970),
                                letterSpacing: -0.3,
                              ),
                            ),
                            TextSpan(
                              text: 'tm',
                              style: TextStyle(
                                fontSize: size * 0.28,
                                fontWeight: FontWeight.w900,
                                color: const Color(0xFF00BAF2),
                                letterSpacing: -0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                height: math.max(3.5, size * 0.14),
                color: const Color(0xFF00BAF2),
              ),
            ],
          ),
        );
      case 'UPI_BHIM':
        return Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.10),
          decoration: BoxDecoration(
            color: const Color(0xFF005B52),
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: CustomPaint(
                  size: Size(size * 0.66, size * 0.42),
                  painter: _UpiChevronsPainter(),
                ),
              ),
              Text(
                'BHIM',
                style: TextStyle(
                  fontSize: size * 0.20,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: 0.3,
                  height: 1.0,
                ),
              ),
            ],
          ),
        );
      default:
        return Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(size * 0.24),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: CustomPaint(
                  size: Size(size * 0.72, size * 0.42),
                  painter: _UpiChevronsPainter(),
                ),
              ),
              Text(
                'UPI',
                style: TextStyle(
                  fontSize: size * 0.21,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF374151),
                  letterSpacing: 0.4,
                  height: 1.0,
                ),
              ),
            ],
          ),
        );
    }
  }
}

class _GoogleGLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) * 0.40;
    final stroke = r * 0.42;
    final rect = Rect.fromCircle(center: c, radius: r);

    Paint arcPaint(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;

    // Red top
    canvas.drawArc(rect, -math.pi * 0.85, math.pi * 0.58, false, arcPaint(const Color(0xFFEA4335)));
    // Yellow left-top
    canvas.drawArc(rect, math.pi * 0.76, math.pi * 0.40, false, arcPaint(const Color(0xFFFBBC05)));
    // Green bottom
    canvas.drawArc(rect, math.pi * 0.14, math.pi * 0.64, false, arcPaint(const Color(0xFF34A853)));
    // Blue right segment
    canvas.drawArc(rect, -math.pi * 0.04, math.pi * 0.24, false, arcPaint(const Color(0xFF4285F4)));

    // Blue horizontal crossbar
    final barPaint = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.fill;
    canvas.drawRect(
      Rect.fromLTWH(c.dx, c.dy - stroke * 0.46, r + stroke * 0.45, stroke * 0.92),
      barPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _UpiChevronsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final orangePath = Path()
      ..moveTo(w * 0.36, h * 0.08)
      ..lineTo(w * 0.62, h * 0.50)
      ..lineTo(w * 0.22, h * 0.92)
      ..lineTo(w * 0.42, h * 0.50)
      ..close();
    canvas.drawPath(orangePath, Paint()..color = const Color(0xFFFF6B00));

    final greenPath = Path()
      ..moveTo(w * 0.56, h * 0.08)
      ..lineTo(w * 0.82, h * 0.50)
      ..lineTo(w * 0.42, h * 0.92)
      ..lineTo(w * 0.62, h * 0.50)
      ..close();
    canvas.drawPath(greenPath, Paint()..color = const Color(0xFF098A00));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Official vector card network badge (Visa, Mastercard, RuPay, Amex, Diners, Maestro).
class CardNetworkLogo extends StatelessWidget {
  final String network;
  final double height;

  const CardNetworkLogo({
    super.key,
    required this.network,
    this.height = 24,
  });

  @override
  Widget build(BuildContext context) {
    final norm = network.trim().toUpperCase();
    final width = height * 1.58;

    if (norm.contains('VISA')) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFDDE3EC)),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: Container(
                width: width * 0.22,
                height: height * 0.22,
                decoration: const BoxDecoration(
                  color: Color(0xFFF7B600),
                  borderRadius: BorderRadius.only(topLeft: Radius.circular(4)),
                ),
              ),
            ),
            Center(
              child: Text(
                'VISA',
                style: TextStyle(
                  fontSize: height * 0.48,
                  fontWeight: FontWeight.w900,
                  fontStyle: FontStyle.italic,
                  color: const Color(0xFF1434CB),
                  letterSpacing: 0.4,
                  height: 1.0,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (norm.contains('MASTER')) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF1A1F36),
          borderRadius: BorderRadius.circular(5),
        ),
        child: CustomPaint(painter: _MastercardPainter()),
      );
    }

    if (norm.contains('RUPAY')) {
      return Container(
        width: width * 1.08,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFDDE3EC)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Ru',
                style: TextStyle(
                  fontSize: height * 0.46,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF1A1F71),
                ),
              ),
              Text(
                'Pay',
                style: TextStyle(
                  fontSize: height * 0.46,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFFF37021),
                ),
              ),
              const SizedBox(width: 2),
              SizedBox(
                width: height * 0.38,
                height: height * 0.44,
                child: CustomPaint(painter: _UpiChevronsPainter()),
              ),
            ],
          ),
        ),
      );
    }

    if (norm.contains('AMEX') || norm.contains('AMERICAN')) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF006FCF),
          borderRadius: BorderRadius.circular(5),
        ),
        alignment: Alignment.center,
        child: Text(
          'AMEX',
          style: TextStyle(
            fontSize: height * 0.36,
            fontWeight: FontWeight.w900,
            color: Colors.white,
            letterSpacing: 0.4,
          ),
        ),
      );
    }

    if (norm.contains('DINER')) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFDDE3EC)),
        ),
        child: Center(
          child: Container(
            width: height * 0.68,
            height: height * 0.68,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF004A97),
            ),
            alignment: Alignment.center,
            child: Text(
              'DC',
              style: TextStyle(
                fontSize: height * 0.28,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
    }

    if (norm.contains('MAESTRO')) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFDDE3EC)),
        ),
        child: CustomPaint(painter: _MastercardPainter(isMaestro: true)),
      );
    }

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xFFD1D5DB)),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.credit_card, size: height * 0.64, color: const Color(0xFF374151)),
    );
  }
}

class _MastercardPainter extends CustomPainter {
  final bool isMaestro;
  _MastercardPainter({this.isMaestro = false});

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final r = size.height * 0.33;
    final dx = r * 0.56;
    final leftColor = isMaestro ? const Color(0xFFEB001B) : const Color(0xFFEB001B);
    final rightColor = isMaestro ? const Color(0xFF0099DF) : const Color(0xFFF79E1B);
    final overlapColor = isMaestro ? const Color(0xFF7375CF) : const Color(0xFFFF5F00);

    final c1 = Offset(size.width / 2 - dx, cy);
    final c2 = Offset(size.width / 2 + dx, cy);

    canvas.drawCircle(c1, r, Paint()..color = leftColor);
    canvas.drawCircle(c2, r, Paint()..color = rightColor);

    final p1 = Path()..addOval(Rect.fromCircle(center: c1, radius: r));
    final p2 = Path()..addOval(Rect.fromCircle(center: c2, radius: r));
    final intersect = Path.combine(PathOperation.intersect, p1, p2);
    canvas.drawPath(intersect, Paint()..color = overlapColor);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Compact strip of Visa + Mastercard + RuPay logos for Card headers & checkout.
class CardNetworksStrip extends StatelessWidget {
  final double height;
  const CardNetworksStrip({super.key, this.height = 20});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CardNetworkLogo(network: 'VISA', height: height),
        const SizedBox(width: 4),
        CardNetworkLogo(network: 'MASTERCARD', height: height),
        const SizedBox(width: 4),
        CardNetworkLogo(network: 'RUPAY', height: height),
      ],
    );
  }
}

/// Official bank logo badge rendered crisply with authentic bank brand geometry.
class BankLogoBadge extends StatelessWidget {
  final String bankCode;
  final String? bankName;
  final double size;

  const BankLogoBadge({
    super.key,
    required this.bankCode,
    this.bankName,
    this.size = 36,
  });

  String _normalizedCode() {
    final upper = bankCode.trim().toUpperCase();
    if (upper.startsWith('SBIN') || upper == 'SBI') return 'SBIN';
    if (upper.startsWith('HDFC')) return 'HDFC';
    if (upper.startsWith('ICIC')) return 'ICIC';
    if (upper.startsWith('UTIB') || upper == 'AXIS') return 'UTIB';
    if (upper.startsWith('KKBK') || upper.contains('KOTAK')) return 'KKBK';
    if (upper.startsWith('BARB') || upper == 'BOB') return 'BARB';
    if (upper.startsWith('PUNB') || upper == 'PNB') return 'PUNB';
    if (upper.startsWith('CNRB')) return 'CNRB';
    if (upper.startsWith('UBIN')) return 'UBIN';
    if (upper.startsWith('IDIB')) return 'IDIB';
    if (upper.startsWith('YESB')) return 'YESB';
    if (upper.startsWith('INDB')) return 'INDB';
    if (upper.startsWith('IDFB')) return 'IDFB';
    if (upper.startsWith('FDRL')) return 'FDRL';
    if (upper.startsWith('IOBA')) return 'IOBA';
    if (upper.startsWith('BKID')) return 'BKID';
    if (upper.startsWith('CBIN')) return 'CBIN';
    if (upper.startsWith('MAHB')) return 'MAHB';
    if (upper.startsWith('UCBA')) return 'UCBA';
    if (upper.startsWith('PSIB')) return 'PSIB';
    if (upper.startsWith('BDBL')) return 'BDBL';
    if (upper.startsWith('KARB')) return 'KARB';
    if (upper.startsWith('SIBL')) return 'SIBL';
    if (upper.startsWith('RATN')) return 'RATN';
    if (upper.startsWith('KVBL')) return 'KVBL';
    if (upper.startsWith('CIUB')) return 'CIUB';
    if (upper.startsWith('TMBL')) return 'TMBL';
    if (upper.startsWith('JAKA')) return 'JAKA';
    return upper;
  }

  @override
  Widget build(BuildContext context) {
    final code = _normalizedCode();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: _BankMarkPainter(code: code, bankName: bankName),
      ),
    );
  }
}

class _BankMarkPainter extends CustomPainter {
  final String code;
  final String? bankName;

  _BankMarkPainter({required this.code, this.bankName});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;

    switch (code) {
      case 'SBIN':
        // Official SBI sky-blue circle + white center & keyhole slot
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF0F9FF));
        canvas.drawCircle(Offset(cx, cy), w * 0.36, Paint()..color = const Color(0xFF00B5EF));
        canvas.drawCircle(Offset(cx, cy), w * 0.11, Paint()..color = Colors.white);
        canvas.drawRect(
          Rect.fromLTWH(cx - w * 0.036, cy, w * 0.072, w * 0.37),
          Paint()..color = Colors.white,
        );
        break;

      case 'HDFC':
        // Official HDFC red square frame + white crossbars + navy center square
        canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
        final pad = w * 0.15;
        final box = Rect.fromLTRB(pad, pad, w - pad, h - pad);
        canvas.drawRect(box, Paint()..color = const Color(0xFFED232A));
        final innerPad = w * 0.27;
        canvas.drawRect(
          Rect.fromLTRB(innerPad, innerPad, w - innerPad, h - innerPad),
          Paint()..color = Colors.white,
        );
        // White cross breaks through red border
        canvas.drawRect(
          Rect.fromLTWH(cx - w * 0.05, pad - 1, w * 0.10, box.height + 2),
          Paint()..color = Colors.white,
        );
        canvas.drawRect(
          Rect.fromLTWH(pad - 1, cy - h * 0.05, box.width + 2, h * 0.10),
          Paint()..color = Colors.white,
        );
        final corePad = w * 0.37;
        canvas.drawRect(
          Rect.fromLTRB(corePad, corePad, w - corePad, h - corePad),
          Paint()..color = const Color(0xFF004C8F),
        );
        break;

      case 'ICIC':
        // ICICI burgundy + saffron sweeping oval crest
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFF7ED));
        canvas.drawCircle(Offset(cx, cy), w * 0.36, Paint()..color = const Color(0xFFB02A30));
        final swoosh = Path()
          ..moveTo(w * 0.25, h * 0.56)
          ..quadraticBezierTo(w * 0.52, h * 0.22, w * 0.76, h * 0.42)
          ..quadraticBezierTo(w * 0.56, h * 0.48, w * 0.34, h * 0.68)
          ..close();
        canvas.drawPath(swoosh, Paint()..color = const Color(0xFFF37E20));
        canvas.drawCircle(Offset(w * 0.54, h * 0.63), w * 0.09, Paint()..color = Colors.white);
        break;

      case 'UTIB':
        // Official Axis Bank burgundy stepped prism "A"
        canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
        final outerA = Path()
          ..moveTo(w * 0.50, h * 0.14)
          ..lineTo(w * 0.85, h * 0.82)
          ..lineTo(w * 0.65, h * 0.82)
          ..lineTo(w * 0.50, h * 0.52)
          ..lineTo(w * 0.35, h * 0.82)
          ..lineTo(w * 0.15, h * 0.82)
          ..close();
        canvas.drawPath(outerA, Paint()..color = const Color(0xFF97144D));
        final step = Path()
          ..moveTo(w * 0.43, h * 0.58)
          ..lineTo(w * 0.60, h * 0.58)
          ..lineTo(w * 0.66, h * 0.70)
          ..lineTo(w * 0.37, h * 0.70)
          ..close();
        canvas.drawPath(step, Paint()..color = const Color(0xFF97144D));
        break;

      case 'KKBK':
        // Official Kotak red square with blue infinity emblem
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFED1C24));
        final stroke = w * 0.11;
        final loopPaint = Paint()
          ..color = const Color(0xFF003874)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke;
        canvas.drawCircle(Offset(w * 0.37, cy), w * 0.16, loopPaint);
        canvas.drawCircle(Offset(w * 0.63, cy), w * 0.16, loopPaint);
        canvas.drawCircle(Offset(w * 0.37, cy), w * 0.06, Paint()..color = Colors.white);
        canvas.drawCircle(Offset(w * 0.63, cy), w * 0.06, Paint()..color = Colors.white);
        break;

      case 'BARB':
        // Official Bank of Baroda vermilion twin rising sun arches
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF26522));
        final arcPaint = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.09
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, h * 0.66), width: w * 0.64, height: h * 0.56),
          math.pi,
          math.pi,
          false,
          arcPaint,
        );
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, h * 0.66), width: w * 0.36, height: h * 0.32),
          math.pi,
          math.pi,
          false,
          arcPaint,
        );
        canvas.drawRect(
          Rect.fromLTWH(w * 0.18, h * 0.66, w * 0.64, w * 0.08),
          Paint()..color = Colors.white,
        );
        break;

      case 'PUNB':
        // PNB maroon crest with golden triple flame spokes
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFA20A3A));
        final gold = Paint()
          ..color = const Color(0xFFFFCC00)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.09
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, cy), width: w * 0.56, height: h * 0.56),
          -math.pi * 0.85,
          math.pi * 1.45,
          false,
          gold,
        );
        canvas.drawLine(Offset(cx, cy), Offset(cx, h * 0.18), gold);
        canvas.drawCircle(Offset(cx, cy), w * 0.11, Paint()..color = Colors.white);
        break;

      case 'CNRB':
        // Canara Bank cyan + amber twin interlocking triangles
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFECFEFF));
        final t1 = Path()
          ..moveTo(cx, h * 0.16)
          ..lineTo(w * 0.80, cy)
          ..lineTo(cx, h * 0.66)
          ..lineTo(w * 0.20, cy)
          ..close();
        canvas.drawPath(t1, Paint()..color = const Color(0xFF00AEEF));
        final t2 = Path()
          ..moveTo(cx, h * 0.34)
          ..lineTo(w * 0.72, h * 0.62)
          ..lineTo(cx, h * 0.84)
          ..lineTo(w * 0.28, h * 0.62)
          ..close();
        canvas.drawPath(t2, Paint()..color = const Color(0xFFFDB813));
        break;

      case 'UBIN':
        // Union Bank red & blue interlocking U
        canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
        final uBlue = Paint()
          ..color = const Color(0xFF005AAA)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.12
          ..strokeCap = StrokeCap.round;
        final uRed = Paint()
          ..color = const Color(0xFFE31837)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.12
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(
          Rect.fromLTWH(w * 0.20, h * 0.24, w * 0.44, h * 0.52),
          0,
          math.pi,
          false,
          uBlue,
        );
        canvas.drawArc(
          Rect.fromLTWH(w * 0.36, h * 0.24, w * 0.44, h * 0.52),
          math.pi,
          math.pi,
          false,
          uRed,
        );
        break;

      case 'IDIB':
        // Indian Bank navy & saffron triple arc
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1B3C87));
        final orange = Paint()
          ..color = const Color(0xFFF58220)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.08
          ..strokeCap = StrokeCap.round;
        canvas.drawCircle(Offset(cx, cy), w * 0.28, orange);
        canvas.drawCircle(Offset(cx, cy), w * 0.14, Paint()..color = Colors.white);
        break;

      case 'YESB':
        // Yes Bank navy + red checkmark tick
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF00529B));
        final tick = Path()
          ..moveTo(w * 0.22, h * 0.52)
          ..lineTo(w * 0.44, h * 0.72)
          ..lineTo(w * 0.78, h * 0.28);
        canvas.drawPath(
          tick,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.12
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawCircle(Offset(w * 0.78, h * 0.28), w * 0.08, Paint()..color = const Color(0xFFED1C24));
        break;

      case 'INDB':
        // IndusInd deep maroon + gold arch
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF9B2428));
        canvas.drawArc(
          Rect.fromLTWH(w * 0.20, h * 0.24, w * 0.60, h * 0.60),
          math.pi * 1.1,
          math.pi * 0.8,
          false,
          Paint()
            ..color = const Color(0xFFF3C668)
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.11
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(Offset(cx, cy + h * 0.10), w * 0.10, Paint()..color = Colors.white);
        break;

      case 'IDFB':
        // IDFC FIRST deep crimson 3 ladder bars
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF9C1D26));
        for (int i = 0; i < 3; i++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(w * 0.20, h * (0.25 + i * 0.20), w * (0.60 - i * 0.12), h * 0.11),
              const Radius.circular(2),
            ),
            Paint()..color = Colors.white,
          );
        }
        break;

      case 'FDRL':
        // Federal Bank blue + gold stripes
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF004B8D));
        canvas.drawRect(Rect.fromLTWH(w * 0.18, h * 0.28, w * 0.64, h * 0.12), Paint()..color = const Color(0xFFFDB913));
        canvas.drawRect(Rect.fromLTWH(w * 0.18, h * 0.46, w * 0.50, h * 0.12), Paint()..color = Colors.white);
        canvas.drawRect(Rect.fromLTWH(w * 0.18, h * 0.64, w * 0.36, h * 0.12), Paint()..color = const Color(0xFFFDB913));
        break;

      case 'BKID':
        // Bank of India blue + 5-point orange Star
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF005BAB));
        final star = Path();
        for (int i = 0; i < 5; i++) {
          final outerA = -math.pi / 2 + i * 2 * math.pi / 5;
          final innerA = outerA + math.pi / 5;
          final ox = cx + w * 0.34 * math.cos(outerA);
          final oy = cy + h * 0.34 * math.sin(outerA);
          final ix = cx + w * 0.15 * math.cos(innerA);
          final iy = cy + h * 0.15 * math.sin(innerA);
          if (i == 0) {
            star.moveTo(ox, oy);
          } else {
            star.lineTo(ox, oy);
          }
          star.lineTo(ix, iy);
        }
        star.close();
        canvas.drawPath(star, Paint()..color = const Color(0xFFF37021));
        break;

      default:
        // Color-matched monogram shield for all remaining Indian banks (IOBA, CBIN, MAHB, UCBA, PSIB, BDBL, etc.)
        final style = _fallbackBankPalette(code);
        canvas.drawRect(Offset.zero & size, Paint()..color = style.$1);
        canvas.drawCircle(Offset(w * 0.85, h * 0.15), w * 0.28, Paint()..color = style.$2.withValues(alpha: 0.28));
        final textPainter = TextPainter(
          text: TextSpan(
            text: _shortBankTag(code, bankName),
            style: TextStyle(
              color: Colors.white,
              fontSize: w * 0.30,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.2,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        textPainter.paint(
          canvas,
          Offset(cx - textPainter.width / 2, cy - textPainter.height / 2),
        );
        break;
    }
  }

  static (Color, Color) _fallbackBankPalette(String code) {
    switch (code) {
      case 'IOBA':
        return (const Color(0xFF0054A6), const Color(0xFF38BDF8));
      case 'CBIN':
        return (const Color(0xFF004F9F), const Color(0xFFEE1C25));
      case 'MAHB':
        return (const Color(0xFF0072BC), const Color(0xFFF59E0B));
      case 'UCBA':
        return (const Color(0xFF0066B3), const Color(0xFFFFD100));
      case 'PSIB':
        return (const Color(0xFF1E7F43), const Color(0xFFF59E0B));
      case 'BDBL':
        return (const Color(0xFFD71920), const Color(0xFF0033A0));
      case 'KARB':
        return (const Color(0xFF6B1D57), const Color(0xFFFBBF24));
      case 'SIBL':
        return (const Color(0xFFD71920), Colors.white);
      case 'RATN':
        return (const Color(0xFF1D3583), const Color(0xFFE31E24));
      case 'KVBL':
        return (const Color(0xFF006838), const Color(0xFFFBBF24));
      case 'CIUB':
        return (const Color(0xFF1E3A8A), const Color(0xFFF59E0B));
      case 'TMBL':
        return (const Color(0xFF581C87), const Color(0xFFFBBF24));
      case 'JAKA':
        return (const Color(0xFF005A32), const Color(0xFF6EE7B7));
      case 'IBKL':
        return (const Color(0xFF00796B), const Color(0xFFF59E0B));
      default:
        return (const Color(0xFF0F766E), const Color(0xFF99F6E4));
    }
  }

  static String _shortBankTag(String code, String? bankName) {
    switch (code) {
      case 'IOBA':
        return 'IOB';
      case 'CBIN':
        return 'CBI';
      case 'MAHB':
        return 'BOM';
      case 'UCBA':
        return 'UCO';
      case 'PSIB':
        return 'PSB';
      case 'BDBL':
        return 'BDN';
      case 'KARB':
        return 'KBL';
      case 'SIBL':
        return 'SIB';
      case 'RATN':
        return 'RBL';
      case 'KVBL':
        return 'KVB';
      case 'CIUB':
        return 'CUB';
      case 'TMBL':
        return 'TMB';
      case 'JAKA':
        return 'J&K';
      case 'IBKL':
        return 'IDBI';
      default:
        if (code.length >= 3) return code.substring(0, math.min(4, code.length));
        if (bankName != null && bankName.trim().length >= 2) {
          return bankName.trim().substring(0, 2).toUpperCase();
        }
        return 'BNK';
    }
  }

  @override
  bool shouldRepaint(covariant _BankMarkPainter oldDelegate) =>
      oldDelegate.code != code || oldDelegate.bankName != bankName;
}
