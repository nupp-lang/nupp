// fannkuch-redux: flip prefixes of every permutation of `n` items, reporting
// the most flips any permutation takes and a checksum over them all.
package bgame;

import java.nio.charset.StandardCharsets;

final class FannkuchRedux {
    static byte[] run(int n, byte[] input) {
        int[] perm = new int[n];
        int[] perm1 = new int[n];
        int[] count = new int[n];
        for (int i = 0; i < n; i++) {
            perm1[i] = i;
        }
        int maxFlips = 0;
        int checksum = 0;
        long permutation = 0;
        int r = n;
        while (true) {
            while (r != 1) {
                count[r - 1] = r;
                r--;
            }

            System.arraycopy(perm1, 0, perm, 0, n);
            int flips = 0;
            int k = perm[0];
            while (k != 0) {
                for (int low = 0, high = k; low < high; low++, high--) {
                    int held = perm[low];
                    perm[low] = perm[high];
                    perm[high] = held;
                }
                flips++;
                k = perm[0];
            }
            maxFlips = Math.max(maxFlips, flips);
            checksum += permutation % 2 == 0 ? flips : -flips;

            while (true) {
                if (r == n) {
                    String out = checksum + "\nPfannkuchen(" + n + ") = " + maxFlips + "\n";
                    return out.getBytes(StandardCharsets.US_ASCII);
                }
                int first = perm1[0];
                for (int i = 0; i < r; i++) {
                    perm1[i] = perm1[i + 1];
                }
                perm1[r] = first;
                count[r]--;
                if (count[r] > 0) {
                    break;
                }
                r++;
            }
            permutation++;
        }
    }
}
