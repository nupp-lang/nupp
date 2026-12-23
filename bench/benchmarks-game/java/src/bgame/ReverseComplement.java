// reverse-complement: write each sequence of a fasta file reversed, with every
// base replaced by its complement.
package bgame;

import java.io.ByteArrayOutputStream;

final class ReverseComplement {
    private static final int LINE = 60;
    private static final byte[] COMPLEMENT = complements();

    // Every byte to itself, but for bases and IUPAC codes, which map to their
    // upper-case complements.
    private static byte[] complements() {
        byte[] map = new byte[256];
        for (int i = 0; i < 256; i++) {
            map[i] = (byte) i;
        }
        String from = "ACGTUMRWSYKVHDBN";
        String to = "TGCAAKYWSRMBDHVN";
        for (int i = 0; i < from.length(); i++) {
            map[from.charAt(i)] = (byte) to.charAt(i);
            map[Character.toLowerCase(from.charAt(i))] = (byte) to.charAt(i);
        }
        return map;
    }

    private static void flush(ByteArrayOutputStream out, byte[] input, int headerStart, int headerEnd,
            ByteArrayOutputStream sequence) {
        if (headerStart < 0) {
            return;
        }
        out.write(input, headerStart, headerEnd - headerStart);
        out.write('\n');
        byte[] bases = sequence.toByteArray();
        int length = bases.length;
        byte[] reversed = new byte[length];
        for (int i = 0; i < length; i++) {
            reversed[i] = COMPLEMENT[bases[length - 1 - i] & 0xff];
        }
        for (int start = 0; start < length; start += LINE) {
            out.write(reversed, start, Math.min(LINE, length - start));
            out.write('\n');
        }
    }

    static byte[] run(int n, byte[] input) {
        ByteArrayOutputStream out = new ByteArrayOutputStream(input.length);
        ByteArrayOutputStream sequence = new ByteArrayOutputStream();
        int headerStart = -1;
        int headerEnd = -1;
        int start = 0;
        while (start < input.length) {
            int end = start;
            while (end < input.length && input[end] != '\n') {
                end++;
            }
            if (end > start) {
                if (input[start] == '>') {
                    flush(out, input, headerStart, headerEnd, sequence);
                    headerStart = start;
                    headerEnd = end;
                    sequence.reset();
                } else {
                    sequence.write(input, start, end - start);
                }
            }
            start = end + 1;
        }
        flush(out, input, headerStart, headerEnd, sequence);
        return out.toByteArray();
    }
}
