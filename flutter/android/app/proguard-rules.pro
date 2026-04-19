# MediaPipe proto classes are referenced by ML Kit but not shipped in the AAR.
# R8 needs to be told to ignore them rather than fail the build.
-dontwarn com.google.mediapipe.proto.CalculatorProfileProto$CalculatorProfile
-dontwarn com.google.mediapipe.proto.GraphTemplateProto$CalculatorGraphTemplate
