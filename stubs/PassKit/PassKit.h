#import <Foundation/Foundation.h>
#ifndef STUB_PASSKIT
#define STUB_PASSKIT
#define PKPaymentNetworkAmex @"AmEx"
#define PKPaymentNetworkMasterCard @"MasterCard"
#define PKPaymentNetworkVisa @"Visa"
extern NSString *PKPaymentNetworkDiscover;
enum { PKMerchantCapability3DS = 1 };
@interface PKPaymentSummaryItem : NSObject
@property NSDecimalNumber *amount;
@end
@interface PKPaymentRequest : NSObject
@property (copy) NSString *merchantIdentifier, *countryCode, *currencyCode;
@property (copy) NSArray *supportedNetworks, *paymentSummaryItems;
@property NSUInteger merchantCapabilities;
@end
@interface PKPayment : NSObject
@end
@interface PKPaymentAuthorizationViewController : NSObject
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks;
@end
#endif
