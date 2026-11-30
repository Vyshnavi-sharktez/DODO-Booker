# Razorpay Flutter / Android SDK ProGuard & R8 rules
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes JavascriptInterface
-keepattributes *Annotation*

-dontwarn com.razorpay.**
-keep class com.razorpay.** {*;}

-optimizations !method/inlining/*

-keepclasseswithmembers class * {
  public void onPayment*(...);
}

-keep class * implements com.razorpay.PaymentResultWithDataListener {*;}
-keep class * implements com.razorpay.PaymentResultListener {*;}
-keep class * implements com.razorpay.ExternalWalletListener {*;}
