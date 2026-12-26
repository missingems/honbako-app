package android.os;

public class Build {
    public static final String UNKNOWN = "unknown";
    public static final String BOARD = UNKNOWN, BOOTLOADER = UNKNOWN, HARDWARE = UNKNOWN, HOST = UNKNOWN, RADIO = UNKNOWN, SERIAL = UNKNOWN, USER = UNKNOWN;
    public static final String BRAND = "generic", DEVICE = "generic", PRODUCT = "generic", MANUFACTURER = "generic", MODEL = "Android";
    public static final String ID = "UP1A.231005.007", DISPLAY = ID, TAGS = "release-keys", TYPE = "user";
    public static final String FINGERPRINT = "generic/generic/generic:14/" + ID + "/1:user/release-keys";
    public static final String CPU_ABI = "arm64-v8a", CPU_ABI2 = "";
    public static final String[] SUPPORTED_ABIS = {CPU_ABI}, SUPPORTED_64_BIT_ABIS = {CPU_ABI}, SUPPORTED_32_BIT_ABIS = {};
    public static final long TIME = 0;

    private Build() {}

    public static class VERSION {
        public static final String RELEASE = "14", CODENAME = "REL", INCREMENTAL = "1", BASE_OS = "", SECURITY_PATCH = "2023-10-05", SDK = "34";
        public static final int SDK_INT = 0, PREVIEW_SDK_INT = 0;
        private VERSION() {}
    }
}
