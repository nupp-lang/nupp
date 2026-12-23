// fasta: write three DNA sequences, one repeating a fixed fragment and two
// drawn from weighted alphabets by a linear congruential generator.
package bgame;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

final class Fasta {
    private static final int LINE = 60;
    private static final int IM = 139968;
    private static final int IA = 3877;
    private static final int IC = 29573;

    private static final String ALU = "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
            + "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
            + "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
            + "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
            + "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
            + "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
            + "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

    private static final byte[] IUB_SYMBOLS = "acgtBDHKMNRSVWY".getBytes(StandardCharsets.US_ASCII);
    private static final double[] IUB_WEIGHTS = {
        0.27, 0.12, 0.12, 0.27, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02
    };
    private static final byte[] HOMO_SAPIENS_SYMBOLS = "acgt".getBytes(StandardCharsets.US_ASCII);
    private static final double[] HOMO_SAPIENS_WEIGHTS = {
        0.3029549426680, 0.1979883004921, 0.1975473066391, 0.3015094502008
    };

    private static final class Random {
        private int last = 42;

        double next(double max) {
            last = (last * IA + IC) % IM;
            return max * last / IM;
        }
    }

    private static void repeated(ByteArrayOutputStream out, String header, String source, int n) {
        out.writeBytes(header.getBytes(StandardCharsets.US_ASCII));
        byte[] doubled = (source + source).getBytes(StandardCharsets.US_ASCII);
        int start = 0;
        for (int remaining = n; remaining > 0; ) {
            int width = Math.min(LINE, remaining);
            out.write(doubled, start, width);
            out.write('\n');
            start = (start + width) % source.length();
            remaining -= width;
        }
    }

    private static void drawn(ByteArrayOutputStream out, String header, byte[] symbols, double[] weights, int n,
            Random random) {
        out.writeBytes(header.getBytes(StandardCharsets.US_ASCII));
        double[] cumulative = new double[weights.length];
        double total = 0.0;
        for (int i = 0; i < weights.length; i++) {
            total += weights[i];
            cumulative[i] = total;
        }
        byte[] line = new byte[LINE + 1];
        for (int remaining = n; remaining > 0; ) {
            int width = Math.min(LINE, remaining);
            for (int column = 0; column < width; column++) {
                double r = random.next(1.0);
                int chosen = symbols.length - 1;
                for (int i = 0; i < cumulative.length; i++) {
                    if (r < cumulative[i]) {
                        chosen = i;
                        break;
                    }
                }
                line[column] = symbols[chosen];
            }
            line[width] = '\n';
            out.write(line, 0, width + 1);
            remaining -= width;
        }
    }

    static byte[] run(int n, byte[] input) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        Random random = new Random();
        repeated(out, ">ONE Homo sapiens alu\n", ALU, n * 2);
        drawn(out, ">TWO IUB ambiguity codes\n", IUB_SYMBOLS, IUB_WEIGHTS, n * 3, random);
        drawn(out, ">THREE Homo sapiens frequency\n", HOMO_SAPIENS_SYMBOLS, HOMO_SAPIENS_WEIGHTS, n * 5, random);
        return out.toByteArray();
    }
}
