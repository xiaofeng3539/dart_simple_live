import com.simplelive.interpolationlab.InferenceStats;
public class InferenceStatsTest {
    public static void main(String[] args) {
        check(InferenceStats.p95(new double[]{1, 2, 3, 4, 100}) == 100, "nearest rank p95");
        check(!InferenceStats.meetsInferenceBudget(new double[]{17, 18, 20}), "reject slower than 60 new frames/s");
        check(InferenceStats.meetsInferenceBudget(new double[]{8, 9, 10}), "inference-only budget");
        check(!InferenceStats.meetsInferenceBudget(new double[]{}), "empty measurements cannot pass");
        check(!InferenceStats.meetsInferenceBudget(new double[]{Double.NaN}), "invalid measurement cannot pass");
        check(!InferenceStats.meetsInferenceBudget(new double[]{-1}), "negative measurement cannot pass");
        System.out.println("PASS 6 inference statistics checks; not an end-to-end playback verdict");
    }
    private static void check(boolean value, String message) { if (!value) throw new AssertionError(message); }
}
