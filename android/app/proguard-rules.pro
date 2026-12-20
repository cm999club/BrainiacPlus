# ML Kit (barcode scanning) finds its parts at runtime through Firebase-style
# component registrars. R8 full mode renames and merges the internal classes
# those registrars hand out, so BarcodeScanning.getClient() gets null back and
# the QR scanner crashed in release builds only. Keep ML Kit as it ships.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode_bundled.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-keep class com.google.android.gms.internal.mlkit_common.** { *; }
-keep class com.google.firebase.components.** { *; }
