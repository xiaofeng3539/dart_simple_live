package com.simplelive.interpolationlab;
import java.util.Arrays;
public final class InferenceStats {
    private InferenceStats() {}
    public static double p95(double[] values) {
        if (values.length == 0) return Double.NaN;
        double[] sorted = values.clone();
        for (double v : sorted) if (!Double.isFinite(v) || v < 0) return Double.NaN;
        Arrays.sort(sorted);
        return sorted[(int)Math.ceil(sorted.length * 0.95) - 1];
    }
    public static boolean meetsInferenceBudget(double[] values) {
        double p95 = p95(values);
        // Necessary inference-only condition, never sufficient for playback acceptance.
        return Double.isFinite(p95) && p95 <= 1000.0 / 60;
    }
}
