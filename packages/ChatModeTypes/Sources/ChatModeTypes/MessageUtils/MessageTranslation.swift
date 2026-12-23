import Postbox
import TelegramCore

public extension Message {
    var audioTranscription: AudioTranscriptionMessageAttribute? {
        for attr in attributes {
            if let attr = attr as? AudioTranscriptionMessageAttribute {
                return attr
            }
        }
        return nil
    }

    func translationAttribute(toLang: String) -> TranslationMessageAttribute? {
        for attr in attributes {
            if let attr = attr as? TranslationMessageAttribute, attr.toLang == toLang {
                return attr
            }
        }
        return nil
    }

    func hasTranslationAttribute(toLang: String) -> Bool {
        for attr in attributes {
            if let attr = attr as? TranslationMessageAttribute, attr.toLang == toLang {
                if let poll = self.media.first as? TelegramMediaPoll {
                    if poll.results.solution != nil {
                        return attr.pollSolution != nil
                    }
                }
                return true
            }
        }
        return false
    }

    var summarizeAttribute: SummarizationMessageAttribute? {
        for attr in attributes {
            if let attr = attr as? SummarizationMessageAttribute {
                return attr
            }
        }
        return nil
    }
}

public extension TelegramMediaPoll {
    var textForTranslation: (text: String, entities: [MessageTextEntity]) {
        var text = self.text
        var entities = textEntities
        text += "\n"
        for option in options {
            text += "\n🔘 \(option.text)"
            for entity in option.entities {
                var current = entity
                current.range = entity.range.lowerBound + text.utf16.count - option.text.utf16.count ..< entity.range.upperBound + text.utf16.count - option.text.utf16.count
                entities.append(current)
            }
        }
        return (text, entities)
    }

    func translated(_ attribute: TranslationMessageAttribute) -> TelegramMediaPoll {
        var options = self.options
        if attribute.additional.count == options.count {
            for (index, option) in options.enumerated() {
                options[index] = TelegramMediaPollOption(text: attribute.additional[index].text, entities: attribute.additional[index].entities,
                                                         opaqueIdentifier: option.opaqueIdentifier, media: option.media, date: option.date, addedBy: option.addedBy)
            }
        }
        let solution: TelegramMediaPollResults.Solution?
        if let value = attribute.pollSolution {
            solution = .init(text: value.text, entities: value.entities, media: results.solution?.media)
        } else {
            solution = results.solution
        }
        let translatedResults = TelegramMediaPollResults(voters: results.voters, totalVoters: results.totalVoters, recentVoters: results.recentVoters, solution: solution,
                                                         hasUnseenVotes: results.hasUnseenVotes, canViewStats: results.canViewStats)
        return TelegramMediaPoll(pollId: pollId, publicity: publicity, kind: kind, text: attribute.text, textEntities: attribute.entities, options: options,
                                 correctAnswers: correctAnswers, results: translatedResults, isClosed: isClosed, deadlineTimeout: deadlineTimeout, deadlineDate: deadlineDate,
                                 pollHash: pollHash, openAnswers: openAnswers, revotingDisabled: revotingDisabled, shuffleAnswers: shuffleAnswers,
                                 hideResultsUntilClose: hideResultsUntilClose, isCreator: isCreator, attachedMedia: attachedMedia,
                                 restrictToSubscribers: restrictToSubscribers, countries: countries)
    }
}
