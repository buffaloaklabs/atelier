import AtelierCore
import Foundation
import Testing

struct DataDirectoryTests {
    @Test func theVariableWins() {
        #expect(DataDirectory.url(environment: ["ATELIER_DATA_DIR": "/tmp/atelier-x"]).path == "/tmp/atelier-x")
    }

    @Test func anEmptyVariableIsIgnored() {
        #expect(DataDirectory.url(environment: ["ATELIER_DATA_DIR": ""]).path.hasSuffix("Application Support/Atelier"))
    }

    @Test func playbookPathsSitUnderIt() {
        let environment = ["ATELIER_DATA_DIR": "/tmp/atelier-x"]
        #expect(Playbook.standardOverride(environment: environment).path == "/tmp/atelier-x/playbook")
        #expect(Playbook.standardPersonalProfile(environment: environment).path == "/tmp/atelier-x/profile.md")
    }
}
