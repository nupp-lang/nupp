// Runs one program of the subset several times in one process.
//
//     java -cp CLASSES bgame.Main NAME N ITERATIONS OUTPUT [INPUT]
//
// Reads INPUT once, before the first iteration, writes the first iteration's
// output to OUTPUT, and prints each iteration's wall time in seconds, one line
// each. An iteration whose output differs in length from the first stops the run.
package bgame;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.BiFunction;

public final class Main {
    private static void fail(String message) {
        System.err.println("bgame: " + message);
        System.exit(2);
    }

    public static void main(String[] args) throws IOException {
        if (args.length < 4 || args.length > 5) {
            fail("usage: bgame NAME N ITERATIONS OUTPUT [INPUT]");
        }
        BiFunction<Integer, byte[], byte[]> program = switch (args[0]) {
            case "binary-trees" -> BinaryTrees::run;
            case "fannkuch-redux" -> FannkuchRedux::run;
            case "fasta" -> Fasta::run;
            case "k-nucleotide" -> KNucleotide::run;
            case "mandelbrot" -> Mandelbrot::run;
            case "n-body" -> NBody::run;
            case "reverse-complement" -> ReverseComplement::run;
            case "spectral-norm" -> SpectralNorm::run;
            default -> null;
        };
        if (program == null) {
            fail("no program named " + args[0]);
        }
        int size = Integer.parseInt(args[1]);
        int iterations = Integer.parseInt(args[2]);
        byte[] input = args.length == 5 ? Files.readAllBytes(Path.of(args[4])) : new byte[0];

        int length = 0;
        for (int iteration = 1; iteration <= iterations; iteration++) {
            long started = System.nanoTime();
            byte[] output = program.apply(size, input);
            double elapsed = (System.nanoTime() - started) / 1e9;
            if (iteration == 1) {
                Files.write(Path.of(args[3]), output);
                length = output.length;
            } else if (output.length != length) {
                fail("iteration " + iteration + " wrote " + output.length + " bytes, not " + length);
            }
            System.out.printf("%.9f%n", elapsed);
            System.out.flush();
        }
    }
}
