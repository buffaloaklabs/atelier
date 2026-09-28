import Testing

@testable import AtelierCLIKit

struct AtelierCommandTests {
    @Test func helpNamesTheCommand() {
        let help = AtelierCommand.helpMessage()
        #expect(help.contains("USAGE: atelier"))
    }
}
