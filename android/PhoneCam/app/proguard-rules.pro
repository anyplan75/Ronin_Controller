-keep class com.anyplan75.phonecam.** { *; }
-keep class com.anyplan75.phonecam.NdiNative { *; }
-keepclassmembers class com.anyplan75.phonecam.NdiNative {
    native <methods>;
}
-keep class com.google.mlkit.vision.face.** { *; }
-keep class com.google.mlkit.vision.pose.** { *; }
-dontwarn javax.annotation.**
-dontwarn com.google.mlkit.**
