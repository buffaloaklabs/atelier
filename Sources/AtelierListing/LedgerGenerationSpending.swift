#if os(macOS)
    import AtelierCore
    import AtelierEvals
    import AtelierStudio
    import Foundation

    /// Paid generations in the budget ledger, capped per calendar month in US dollars (decision 441): billed `.api`,
    /// so never against the subscription cap or a launch's count. The cap is read from the settings at each
    /// reservation, so a change in Settings applies to the next generation.
    public final class LedgerGenerationSpending: GenerationSpending {
        private let ledger: BudgetLedger
        private let settings: @Sendable () throws(GenerationSettingsError) -> GenerationSettings
        private let calendar: Calendar
        private let now: @Sendable () -> Date

        public init(
            ledger: BudgetLedger,
            settings: @escaping @Sendable () throws(GenerationSettingsError) -> GenerationSettings,
            calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }
        ) {
            self.ledger = ledger
            self.settings = settings
            self.calendar = calendar
            self.now = now
        }

        /// Over the CLI's ledger and settings in `environment`'s data directory.
        public static func live(environment: [String: String]) -> LedgerGenerationSpending {
            let data = DataDirectory.url(environment: environment)
            return LedgerGenerationSpending(
                ledger: BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil),
                settings: { () throws(GenerationSettingsError) in try GenerationSettings.read(dataDirectory: data) })
        }

        public func monthToDate() async throws(SpendingError) -> Money {
            do {
                return Money(amount: try await ledger.monthSpending(calendar: calendar, now: now()), currency: "USD")
            } catch {
                throw .unusable(String(describing: error))
            }
        }

        public func cap() async throws(SpendingError) -> Money {
            do {
                return Money(amount: try settings().monthlyCapUSD, currency: "USD")
            } catch {
                throw .unusable(error.description)
            }
        }

        public func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation {
            let cap = try await cap()
            do {
                let reservation = try await ledger.reserveSpending(
                    model: service, estimate: estimate.amount, monthlyCap: cap.amount, calendar: calendar, now: now())
                return SpendingReservation(id: reservation.id, service: service, estimate: estimate)
            } catch let error as BudgetError {
                if case .monthlyCapReached(let spent, let estimate, let cap) = error {
                    throw .capReached(SpendingText.capReached(spent: spent, estimate: estimate, cap: cap))
                }
                throw .unusable(error.description)
            } catch {
                throw .unusable(String(describing: error))
            }
        }

        public func settle(_ reservation: SpendingReservation, cost: Money) async {
            // A cost in another currency is recorded as the estimate, which is in dollars. A reservation from an earlier
            // launch, kept in a pending record, is settled by its ID alone.
            let dollars = cost.currency == "USD" ? cost.amount : reservation.estimate.amount
            await ledger.settleSpending(id: reservation.id, succeeded: true, cost: dollars)
        }

        public func release(_ reservation: SpendingReservation) async {
            await ledger.releaseSpending(id: reservation.id)
        }
    }
#endif
