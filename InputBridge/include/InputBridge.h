#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>

typedef NS_ENUM(NSInteger, YapDelivery) {
    YapDeliveryUnavailable, YapDeliverySent, YapDeliveryUncertain, YapDeliveryBlocked,
    YapDeliveryNoCaret, YapDeliveryComposing, YapDeliveryConnecting
};

IMKServer * _Nullable YapStartServer(void);
// What an edit was meant to leave behind, for a later read-only check.
@interface YapReceipt : NSObject
@property(nonatomic) NSRange range;
@property(nonatomic, copy, nullable) NSString *text;
@end

YapDelivery YapInsertNoting(id _Nullable client, NSString * _Nonnull target, NSString * _Nonnull text, YapReceipt * _Nullable receipt, BOOL (NS_NOESCAPE ^ _Nonnull mayCommit)(void));
// Reads only. An editor in another process can acknowledge an edit late.
BOOL YapConfirm(id _Nullable client, NSString * _Nonnull target, YapReceipt * _Nonnull receipt);
YapDelivery YapInsert(id _Nullable client, NSString * _Nonnull target, NSString * _Nonnull text, BOOL (NS_NOESCAPE ^ _Nonnull mayCommit)(void));
BOOL YapCanReceiveReturn(id _Nullable client, NSString * _Nonnull target);
YapDelivery YapInsertForReturn(id _Nullable client, NSString * _Nonnull target, NSString * _Nonnull text, BOOL (NS_NOESCAPE ^ _Nonnull mayCommit)(void));
void YapCheck(void (^ _Nonnull block)(void));
id _Nonnull YapTestClient(id _Nonnull view);

BOOL YapHasComposition(NSRange marked);
BOOL YapIsSafari(NSString * _Nonnull bundleIdentifier);

BOOL YapStageDraft(id _Nullable client, NSString * _Nonnull target, NSString * _Nonnull old, NSString * _Nonnull text, BOOL commit, BOOL (NS_NOESCAPE ^ _Nonnull current)(void));
BOOL YapHasExistingDraft(id _Nullable client, NSString * _Nonnull target);
