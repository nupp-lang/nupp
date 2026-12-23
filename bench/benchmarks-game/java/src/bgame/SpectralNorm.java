// spectral-norm: the spectral norm of an infinite matrix, by ten rounds of the
// power method on its `n` by `n` corner.
package bgame;

import java.nio.charset.StandardCharsets;
import java.util.Locale;

final class SpectralNorm {
    private static double entry(int i, int j) {
        return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1);
    }

    private static void times(double[] v, double[] out) {
        for (int i = 0; i < out.length; i++) {
            double sum = 0.0;
            for (int j = 0; j < v.length; j++) {
                sum += entry(i, j) * v[j];
            }
            out[i] = sum;
        }
    }

    private static void timesTransposed(double[] v, double[] out) {
        for (int i = 0; i < out.length; i++) {
            double sum = 0.0;
            for (int j = 0; j < v.length; j++) {
                sum += entry(j, i) * v[j];
            }
            out[i] = sum;
        }
    }

    private static void timesBoth(double[] v, double[] out, double[] scratch) {
        times(v, scratch);
        timesTransposed(scratch, out);
    }

    static byte[] run(int n, byte[] input) {
        double[] u = new double[n];
        double[] v = new double[n];
        double[] scratch = new double[n];
        java.util.Arrays.fill(u, 1.0);
        for (int i = 0; i < 10; i++) {
            timesBoth(u, v, scratch);
            timesBoth(v, u, scratch);
        }
        double vBv = 0.0;
        double vv = 0.0;
        for (int i = 0; i < n; i++) {
            vBv += u[i] * v[i];
            vv += v[i] * v[i];
        }
        return String.format(Locale.ROOT, "%.9f%n", Math.sqrt(vBv / vv)).getBytes(StandardCharsets.US_ASCII);
    }
}
