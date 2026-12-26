import com.missingems.honbako.runtime.ExtensionBridge;
import com.missingems.honbako.runtime.ExtensionSandbox;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;

public final class SandboxHost {
    public static void main(String[] args) throws Exception {
        try (BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8))) {
            for (String line; (line = input.readLine()) != null;) {
                long start = System.nanoTime();
                String answer = line.equals("status") ? ExtensionSandbox.describe() : ExtensionBridge.execute(line);
                System.out.println((System.nanoTime() - start) / 1_000_000 + "\t" + answer);
                System.out.flush();
            }
        }
    }
}
