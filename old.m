#import "STPAPIClient.h"
#import "STPCardParams.h"
#import "STPCard.h"
#import "STPToken.h"
#import "STPPaymentConfiguration.h"

static id text(id value) { return value ?: [NSNull null]; }

int main(int argc, char **argv) { @autoreleasepool {
    NSString *port = @(argv[1]);
    NSArray *cases = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:NULL];
    NSMutableArray *results = [NSMutableArray array];
    for (NSDictionary *item in cases) { @autoreleasepool {
        STPPaymentConfiguration *configuration = [[STPPaymentConfiguration sharedConfiguration] copy];
        configuration.smsAutofillDisabled = YES;
        configuration.publishableKey = item[@"key"];
        configuration.appleMerchantIdentifier = @"merchant.ph.telegra.Telegraph";
        STPAPIClient *client = [[STPAPIClient alloc] initWithConfiguration:configuration];
        [client setValue:[NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%@/v1", port]] forKey:@"apiURL"];
        STPCardParams *params = [STPCardParams new];
        params.number = item[@"number"];
        params.expMonth = [item[@"month"] integerValue];
        params.expYear = [item[@"year"] integerValue];
        params.cvc = item[@"cvc"];
        params.name = item[@"name"];
        params.addressCountry = item[@"country"];
        params.addressZip = item[@"zip"];
        __block BOOL done = NO;
        [client createTokenWithCard:(STPCard *)params completion:^(STPToken *token, NSError *error) {
            if (error) {
                [results addObject:@{@"domain": error.domain, @"code": @(error.code), @"given": text(error.userInfo[NSLocalizedDescriptionKey]), @"shown": text(error.localizedDescription)}];
            } else if (token.card) {
                [results addObject:@{@"id": token.tokenId, @"brand": [STPAPIClient stringWithCardBrand:token.card.brand], @"last4": token.card.last4}];
            } else {
                [results addObject:@{}];
            }
            done = YES;
        }];
        while (!done) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    } }
    [[NSJSONSerialization dataWithJSONObject:results options:0 error:NULL] writeToFile:@(argv[3]) atomically:YES];
} return 0; }
