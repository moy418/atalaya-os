# Only the lightweight BouncyCastle API is used (no JCA provider), so R8 can shrink it freely.
-dontwarn org.bouncycastle.**
