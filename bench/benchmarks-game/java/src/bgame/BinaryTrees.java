// binary-trees: allocate and walk perfect binary trees of many depths, keeping
// one long-lived tree alive throughout.
package bgame;

import java.nio.charset.StandardCharsets;

final class BinaryTrees {
    private static final int MIN_DEPTH = 4;

    private record Node(Node left, Node right) {}

    private static Node bottomUp(int depth) {
        if (depth == 0) {
            return new Node(null, null);
        }
        return new Node(bottomUp(depth - 1), bottomUp(depth - 1));
    }

    private static long check(Node node) {
        if (node.left == null) {
            return 1;
        }
        return 1 + check(node.left) + check(node.right);
    }

    static byte[] run(int n, byte[] input) {
        int maxDepth = Math.max(MIN_DEPTH + 2, n);
        StringBuilder out = new StringBuilder();
        int stretch = maxDepth + 1;
        out.append("stretch tree of depth ").append(stretch).append("\t check: ").append(check(bottomUp(stretch))).append('\n');

        Node longLived = bottomUp(maxDepth);
        for (int depth = MIN_DEPTH; depth <= maxDepth; depth += 2) {
            int iterations = 1 << (maxDepth - depth + MIN_DEPTH);
            long total = 0;
            for (int i = 0; i < iterations; i++) {
                total += check(bottomUp(depth));
            }
            out.append(iterations).append("\t trees of depth ").append(depth).append("\t check: ").append(total).append('\n');
        }
        out.append("long lived tree of depth ").append(maxDepth).append("\t check: ").append(check(longLived)).append('\n');
        return out.toString().getBytes(StandardCharsets.US_ASCII);
    }
}
