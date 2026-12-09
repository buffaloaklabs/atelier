import Foundation
import Testing

@testable import AtelierStudio

/// `PublicAddress`: only public web addresses are fetched (decision 459).
struct PublicAddressTests {
    @Test(arguments: [
        "https://shop.example.com/p/made-up", "http://images.example.com/a.jpg", "https://93.184.215.14/a.jpg",
        "https://[2606:2800:21f:cb07:6820:80da:af6b:8b2c]/a", "https://cdn.0xcafe.example.com/a",
    ])
    func publicAddressesAreAllowed(_ text: String) throws {
        #expect(PublicAddress.isAllowed(try #require(URL(string: text))))
    }

    @Test(arguments: [
        "http://localhost/a", "http://localhost:8080/a", "http://printer.local/a", "http://nas/a",
        "http://127.0.0.1/a", "http://10.0.0.5/a", "http://172.20.1.1/a", "http://192.168.1.10/a",
        "http://169.254.169.254/latest", "http://0.0.0.0/a", "http://[::1]/a", "http://[fd12::1]/a",
        "http://[fe80::1]/a", "http://[::ffff:10.0.0.1]/a", "http://2130706433/a", "http://127.1/a",
        "http://0x7f.0.0.1/a", "http://0x7f000001/a", "http://0xA9.0xFE.169.254/a", "file:///etc/hosts",
        "ftp://files.example.com/a", "http://router.home.arpa/a", "http://app.localhost/a",
    ])
    func localAndPrivateAddressesAreRefused(_ text: String) throws {
        #expect(!PublicAddress.isAllowed(try #require(URL(string: text))))
    }
}
