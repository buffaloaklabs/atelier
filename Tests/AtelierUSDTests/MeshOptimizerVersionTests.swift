import CMeshOptimizer
import Testing

/// The vendored meshoptimizer is the one decision 436 names: replacing it means replacing every file from a new tag and
/// changing this test with the decision.
struct MeshOptimizerVersionTests {
    @Test func vendoredVersionIsPinned() {
        #expect(MESHOPTIMIZER_VERSION == 1030)
    }
}
