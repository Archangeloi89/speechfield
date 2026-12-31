#import <Foundation/Foundation.h>
/// Runs the block. AVFAudio raises Objective-C exceptions, which Swift cannot catch; here they come back as an error.
FOUNDATION_EXPORT NSError *_Nullable caught(void (NS_NOESCAPE ^_Nonnull block)(void));
