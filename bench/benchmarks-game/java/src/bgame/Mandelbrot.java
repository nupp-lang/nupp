// mandelbrot: plot the Mandelbrot set on an `n` by `n` grid as a portable
// bitmap.
package bgame;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

final class Mandelbrot {
    private static final int ITERATIONS = 50;
    private static final double LIMIT_SQUARED = 4.0;

    static byte[] run(int n, byte[] input) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.writeBytes(("P4\n" + n + " " + n + "\n").getBytes(StandardCharsets.US_ASCII));
        for (int y = 0; y < n; y++) {
            double ci = 2.0 * y / n - 1.0;
            int bits = 0;
            int filled = 0;
            for (int x = 0; x < n; x++) {
                double cr = 2.0 * x / n - 1.5;
                double zr = 0.0;
                double zi = 0.0;
                double tr = 0.0;
                double ti = 0.0;
                for (int i = 0; i < ITERATIONS && tr + ti <= LIMIT_SQUARED; i++) {
                    zi = 2.0 * zr * zi + ci;
                    zr = tr - ti + cr;
                    tr = zr * zr;
                    ti = zi * zi;
                }
                bits <<= 1;
                if (tr + ti <= LIMIT_SQUARED) {
                    bits |= 1;
                }
                filled++;
                if (filled == 8) {
                    out.write(bits);
                    bits = 0;
                    filled = 0;
                } else if (x == n - 1) {
                    bits <<= 8 - n % 8;
                    out.write(bits);
                    bits = 0;
                    filled = 0;
                }
            }
        }
        return out.toByteArray();
    }
}
