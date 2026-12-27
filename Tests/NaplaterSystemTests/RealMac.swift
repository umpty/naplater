import Testing

/// Tests that ask macOS what this process holds. They run one after the other, because each would see the others.
@Suite(.serialized) struct RealMac {}
