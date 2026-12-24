import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Card: Decodable { let key, number, month, year, cvc: String; let name, country, zip: String? }

let cards = try JSONDecoder().decode([Card].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var results: [[String: Any]] = []
for card in cards {
    var request = StripeToken.request(publishableKey: card.key, card: [
        "number": card.number, "exp_month": String(UInt(card.month) ?? 0), "exp_year": String(UInt(card.year) ?? 0), "cvc": card.cvc,
        "name": card.name, "address_country": card.country, "address_zip": card.zip,
    ].compactMapValues { $0 })
    guard request.url?.absoluteString == "https://api.stripe.com/v1/tokens" else { fatalError("address") }
    request.url = URL(string: "http://127.0.0.1:\(CommandLine.arguments[1])/v1/tokens")
    let done = DispatchSemaphore(value: 0)
    var result: [String: Any] = [:]
    URLSession.shared.dataTask(with: request) { data, response, error in
        do {
            let token = try StripeToken(data: data, response: response, error: error)
            if let card = token.card { result = ["id": token.id, "brand": card.brand, "last4": card.last4] }
        } catch {
            let failure = error as NSError
            result = ["domain": failure.domain, "code": failure.code, "given": failure.userInfo[NSLocalizedDescriptionKey] ?? NSNull(), "shown": error.localizedDescription]
        }
        done.signal()
    }.resume()
    done.wait()
    results.append(result)
}
try JSONSerialization.data(withJSONObject: results).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
