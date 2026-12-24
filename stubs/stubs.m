#import <Cocoa/Cocoa.h>
#import "STPImageLibrary.h"
NSString *PKPaymentNetworkDiscover = @"Discover";
@implementation NSImage
@end
@implementation PKPaymentSummaryItem
@end
@implementation PKPaymentRequest
@end
@implementation PKPaymentAuthorizationViewController
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks { return NO; }
@end
@implementation STPImageLibrary
+ (NSImage *)brandImageForCardBrand:(STPCardBrand)brand { return nil; }
+ (NSImage *)templatedBrandImageForCardBrand:(STPCardBrand)brand { return nil; }
@end
