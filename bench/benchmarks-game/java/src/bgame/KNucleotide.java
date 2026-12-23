// k-nucleotide: count every fragment of several lengths in the third sequence
// of a fasta file, through a map keyed by fragment.
package bgame;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

final class KNucleotide {
    private static final String[] QUERIES = {"GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"};

    private static String third(byte[] input) {
        StringBuilder sequence = new StringBuilder();
        boolean inside = false;
        for (String line : new String(input, StandardCharsets.US_ASCII).split("\n")) {
            if (line.isEmpty()) {
                continue;
            }
            if (line.charAt(0) == '>') {
                if (inside) {
                    break;
                }
                inside = line.startsWith(">THREE");
            } else if (inside) {
                sequence.append(line);
            }
        }
        return sequence.toString().toUpperCase(Locale.ROOT);
    }

    private static Map<String, Integer> counts(String sequence, int length) {
        Map<String, Integer> found = new HashMap<>();
        for (int start = 0; start + length <= sequence.length(); start++) {
            found.merge(sequence.substring(start, start + length), 1, Integer::sum);
        }
        return found;
    }

    private static void frequencies(StringBuilder out, String sequence, int length) {
        Map<String, Integer> found = counts(sequence, length);
        List<Map.Entry<String, Integer>> fragments = new ArrayList<>(found.entrySet());
        fragments.sort((a, b) -> !a.getValue().equals(b.getValue())
                ? b.getValue() - a.getValue()
                : a.getKey().compareTo(b.getKey()));
        double total = sequence.length() - length + 1;
        for (Map.Entry<String, Integer> fragment : fragments) {
            out.append(String.format(Locale.ROOT, "%s %.3f%n", fragment.getKey(), 100.0 * fragment.getValue() / total));
        }
        out.append('\n');
    }

    static byte[] run(int n, byte[] input) {
        String sequence = third(input);
        StringBuilder out = new StringBuilder();
        frequencies(out, sequence, 1);
        frequencies(out, sequence, 2);
        for (String query : QUERIES) {
            Map<String, Integer> found = counts(sequence, query.length());
            out.append(found.getOrDefault(query, 0)).append('\t').append(query).append('\n');
        }
        return out.toString().getBytes(StandardCharsets.US_ASCII);
    }
}
