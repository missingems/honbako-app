#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const HBJavaExtensionExecutorErrorDomain;
FOUNDATION_EXPORT const NSUInteger HBJavaExtensionMaximumRequestUTF16Units;
FOUNDATION_EXPORT const NSUInteger HBJavaExtensionMaximumResponseUTF16Units;
FOUNDATION_EXPORT const NSUInteger HBJavaExtensionMaximumImageBytes;

typedef NS_ERROR_ENUM(HBJavaExtensionExecutorErrorDomain, HBJavaExtensionExecutorError) {
    HBJavaExtensionExecutorInvalidRequest = 1,
    HBJavaExtensionExecutorRequestTooLarge,
    HBJavaExtensionExecutorQueueFull,
    HBJavaExtensionExecutorMissingResource,
    HBJavaExtensionExecutorStartupFailed,
    HBJavaExtensionExecutorJavaException,
    HBJavaExtensionExecutorInvalidResponse,
    HBJavaExtensionExecutorResponseTooLarge,
    HBJavaExtensionExecutorUnavailable,
};

NS_SWIFT_NAME(JavaImagePayload)
@interface HBJavaImagePayload : NSObject
@property(nonatomic, readonly, copy) NSData *data;
@property(nonatomic, readonly, copy, nullable) NSString *mediaType;
@property(nonatomic, readonly, copy, nullable) NSString *sha256;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

NS_SWIFT_NAME(JavaExtensionHosting)
@protocol HBJavaExtensionHost <NSObject>
- (nullable NSString *)answer:(NSString *)requestJSON NS_SWIFT_NAME(answer(_:));
- (nullable NSData *)pixelsOfPicture:(NSData *)picture sample:(NSInteger)sample NS_SWIFT_NAME(pixels(ofPicture:sample:));
- (nullable NSData *)pictureFromPixels:(NSData *)pixels width:(NSInteger)width height:(NSInteger)height
                                opaque:(BOOL)opaque png:(BOOL)png quality:(NSInteger)quality
    NS_SWIFT_NAME(picture(fromPixels:width:height:opaque:png:quality:));
@end

NS_SWIFT_NAME(JavaExtensionExecutor)
@interface HBJavaExtensionExecutor : NSObject
+ (instancetype)sharedExecutor NS_SWIFT_NAME(sharedExecutor());
@property(class, nonatomic, readonly) BOOL isAvailable;
@property(class, nonatomic, strong, nullable) id<HBJavaExtensionHost> host;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

- (void)executeJSON:(NSString *)requestJSON
         completion:(void (^)(NSString *_Nullable responseJSON, NSError *_Nullable error))completion
    NS_SWIFT_NAME(execute(json:completion:));

- (void)imageJSON:(NSString *)requestJSON
       completion:(void (^)(HBJavaImagePayload *_Nullable payload, NSError *_Nullable error))completion
    NS_SWIFT_NAME(image(json:completion:));

@end

NS_ASSUME_NONNULL_END
