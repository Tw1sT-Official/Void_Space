# Keep Void Space native classes, widgets, and services
-keep class com.tw1st.void_space.** { *; }

# Keep youtubedl-android & Jackson / Python / FFmpeg reflection
-keep class com.yausername.** { *; }
-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.yausername.**
-dontwarn com.fasterxml.jackson.**

# Keep PDFBox Android
-keep class com.tom_roush.pdfbox.** { *; }
-keep class com.tom_roush.fontbox.** { *; }
-dontwarn com.tom_roush.**
-dontwarn org.bouncycastle.**

# Keep Biometric & Media
-keep class androidx.biometric.** { *; }
-keep class androidx.media.** { *; }
-dontwarn javax.xml.**
-dontwarn java.awt.**
