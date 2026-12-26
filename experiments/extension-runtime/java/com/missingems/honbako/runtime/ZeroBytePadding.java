package com.missingems.honbako.runtime;

import java.security.*;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Arrays;
import javax.crypto.*;

public final class ZeroBytePadding extends Provider {
    ZeroBytePadding() {
        super("HonbakoZeroBytePadding", "1", "AES/CBC filled up with zeros");
        put("Cipher.AES/CBC/ZEROBYTEPADDING", Aes.class.getName());
    }

    public static final class Aes extends CipherSpi {
        private static final int BLOCK = 16;
        private final Cipher aes;
        private final java.io.ByteArrayOutputStream input = new java.io.ByteArrayOutputStream();
        private boolean encrypting;

        public Aes() throws GeneralSecurityException { aes = Cipher.getInstance("AES/CBC/NoPadding"); }

        @Override protected void engineSetMode(String mode) {}
        @Override protected void engineSetPadding(String padding) {}
        @Override protected int engineGetBlockSize() { return BLOCK; }
        @Override protected int engineGetOutputSize(int length) { return input.size() + length + BLOCK; }
        @Override protected byte[] engineGetIV() { return aes.getIV(); }
        @Override protected AlgorithmParameters engineGetParameters() { return aes.getParameters(); }
        @Override protected int engineGetKeySize(Key key) { return key.getEncoded().length * 8; }
        private void begin(int mode) { encrypting = mode == Cipher.ENCRYPT_MODE || mode == Cipher.WRAP_MODE; input.reset(); }
        @Override protected void engineInit(int mode, Key key, SecureRandom random) throws InvalidKeyException { aes.init(mode, key, random); begin(mode); }
        @Override protected void engineInit(int mode, Key key, AlgorithmParameterSpec spec, SecureRandom random)
            throws InvalidKeyException, InvalidAlgorithmParameterException { aes.init(mode, key, spec, random); begin(mode); }
        @Override protected void engineInit(int mode, Key key, AlgorithmParameters parameters, SecureRandom random)
            throws InvalidKeyException, InvalidAlgorithmParameterException { aes.init(mode, key, parameters, random); begin(mode); }

        @Override protected byte[] engineUpdate(byte[] bytes, int offset, int length) { input.write(bytes, offset, length); return new byte[0]; }
        @Override protected int engineUpdate(byte[] bytes, int offset, int length, byte[] output, int at) { input.write(bytes, offset, length); return 0; }
        @Override protected byte[] engineDoFinal(byte[] bytes, int offset, int length) throws IllegalBlockSizeException, BadPaddingException {
            if (bytes != null) input.write(bytes, offset, length);
            byte[] whole = input.toByteArray();
            input.reset();
            if (encrypting) return aes.doFinal(Arrays.copyOf(whole, (whole.length / BLOCK + 1) * BLOCK));
            byte[] plain = aes.doFinal(whole);
            int end = plain.length;
            while (end > 0 && end > plain.length - BLOCK && plain[end - 1] == 0) end--;
            return Arrays.copyOf(plain, end);
        }
        @Override protected int engineDoFinal(byte[] bytes, int offset, int length, byte[] output, int at)
            throws IllegalBlockSizeException, BadPaddingException, ShortBufferException {
            byte[] result = engineDoFinal(bytes, offset, length);
            if (output.length - at < result.length) throw new ShortBufferException();
            System.arraycopy(result, 0, output, at, result.length);
            return result.length;
        }
    }
}
