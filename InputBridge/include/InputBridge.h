#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>

typedef NS_ENUM(NSInteger, YapDelivery) {
    YapDeliveryUnavailable, YapDeliverySent, YapDeliveryUncertain
};

IMKServer * _Nullable YapStartServer(void);
YapDelivery YapInsert(id _Nullable client, NSString * _Nonnull target, NSString * _Nonnull text);
void YapCheck(void (^ _Nonnull block)(void));
id _Nonnull YapTestClient(id _Nonnull view);

BOOL YapHasComposition(NSRange marked);
BOOL YapIsOwnClient(id _Nullable client);
