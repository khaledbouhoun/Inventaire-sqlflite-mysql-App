import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/navigation.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

/// Camera scanner. Reads QR codes and 1D barcodes (EAN, UPC, Code 128...):
/// the plugin scans every format when none is listed. In barcode client
/// mode the frame is wide and short, the shape of a barcode.
class QRViewExample extends StatefulWidget {
  final bool barcodeMode;
  const QRViewExample({super.key, this.barcodeMode = false});

  @override
  State<StatefulWidget> createState() => _QRViewExampleState();
}

class _QRViewExampleState extends State<QRViewExample> with SingleTickerProviderStateMixin {
  final GlobalKey qrKey = GlobalKey(debugLabel: 'QR');
  QRViewController? controller;
  String? qrText;
  bool isScanning = true;
  bool hasScanned = false;
  bool flashOn = false;
  late AnimationController _animationController;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(duration: const Duration(seconds: 2), vsync: this)..repeat(reverse: true);
    _animation = CurvedAnimation(parent: _animationController, curve: Curves.easeInOut);
  }

  Future<void> _toggleFlash() async {
    await controller?.toggleFlash();
    final status = await controller?.getFlashStatus();
    if (mounted) setState(() => flashOn = status ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final barcode = widget.barcodeMode;
    final cutOutWidth = screenWidth * (barcode ? 0.86 : 0.72);
    final cutOutHeight = barcode ? screenWidth * 0.45 : cutOutWidth;
    final codeLabel = barcode ? 'code-barres' : 'code QR';

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        toolbarHeight: 64,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: _GlassButton(icon: Icons.arrow_back_rounded, tooltip: 'Retour', onPressed: () => closeRoute()),
        ),
        title: Text('Scanner le $codeLabel', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 18)),
        centerTitle: true,
      ),
      body: Stack(
        children: [
          QRView(
            key: qrKey,
            onQRViewCreated: _onQRViewCreated,
            overlay: QrScannerOverlayShape(
              borderColor: hasScanned ? AppColor.success : AppColor.primaryColor,
              borderRadius: 24,
              borderLength: 36,
              borderWidth: 6,
              overlayColor: Colors.black.withValues(alpha: 0.6),
              cutOutWidth: cutOutWidth,
              cutOutHeight: cutOutHeight,
            ),
          ),

          // Animated scanning line
          if (isScanning)
            Positioned.fill(
              child: Center(
                child: SizedBox(
                  width: cutOutWidth - 24,
                  height: cutOutHeight - 24,
                  child: AnimatedBuilder(
                    animation: _animation,
                    builder: (context, child) => Align(
                      alignment: Alignment(0, _animation.value * 2 - 1),
                      child: Container(
                        height: 2,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              AppColor.primaryColor.withValues(alpha: 0),
                              AppColor.primaryColor,
                              AppColor.primaryColor.withValues(alpha: 0),
                            ],
                          ),
                          boxShadow: [BoxShadow(color: AppColor.primaryColor.withValues(alpha: 0.6), blurRadius: 12, spreadRadius: 1)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Bottom status / result sheet
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!hasScanned)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: _FlashToggle(on: flashOn, onPressed: _toggleFlash),
                      ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColor.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: hasScanned ? AppColor.success.withValues(alpha: 0.4) : AppColor.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: hasScanned ? AppColor.successSoft : AppColor.primarySoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              hasScanned
                                  ? Icons.check_circle_rounded
                                  : Icons.qr_code_scanner_rounded,
                              color: hasScanned ? AppColor.success : AppColor.primaryColor,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  hasScanned
                                      ? (barcode ? 'Code-barres scanné !' : 'Code QR scanné !')
                                      : 'Positionnez le $codeLabel dans le cadre',
                                  style: AppText.heading.copyWith(color: hasScanned ? AppColor.success : AppColor.black),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  hasScanned ? (qrText ?? '') : 'Le scanner détectera et sélectionnera automatiquement le produit',
                                  style: AppText.muted.copyWith(fontFeatures: hasScanned ? AppText.tabular : null),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onQRViewCreated(QRViewController controller) {
    final AppController appController = Get.find<AppController>();
    this.controller = controller;

    controller.scannedDataStream.listen((scanData) {
      final Map<String, String> nameAndQty = appController.removeQtyFromName(scanData.code!);
      if (!hasScanned && scanData.code != null && scanData.code!.isNotEmpty) {
        setState(() {
          qrText = nameAndQty['cleanName'];
          hasScanned = true;
          isScanning = false;
        });

        controller.pauseCamera();

        debugPrint("QR VALUE: ${nameAndQty['cleanName']}");

        // Automatically return to previous page with result after a short delay
        Future.delayed(const Duration(milliseconds: 800), () {
          if (mounted) closeRoute(nameAndQty['cleanName']);
        });
      }
    });
  }

  @override
  void reassemble() {
    super.reassemble();
    if (controller != null) {
      controller!.pauseCamera();
      controller!.resumeCamera();
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }
}

class _GlassButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  const _GlassButton({required this.icon, required this.tooltip, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      style: IconButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: 0.45), minimumSize: const Size(48, 48)),
      icon: Icon(icon, color: Colors.white),
    );
  }
}

class _FlashToggle extends StatelessWidget {
  final bool on;
  final VoidCallback onPressed;
  const _FlashToggle({required this.on, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: on ? AppColor.warningSoft : Colors.black.withValues(alpha: 0.5),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Icon(on ? Icons.flash_on_rounded : Icons.flash_off_rounded, color: on ? AppColor.warning : Colors.white, size: 28),
        ),
      ),
    );
  }
}
