//
//  DNDNotDisturb.h
//  DNDMyRecording
//
//  勿扰/专注服务层：只暴露“读当前模式 / 取断言 / 撤断言 / 恢复模式”四件事。
//  内部按上游顺序做多路兼容探测，任何一步拿不到就安全返回。
//

#import <Foundation/Foundation.h>

/// 当前生效的专注模式 identifier，取不到返回 nil
FOUNDATION_EXPORT NSString *DNDCurrentModeIdentifier(void);

/// 对系统默认勿扰模式取一条断言，成功返回 YES
FOUNDATION_EXPORT BOOL DNDTakeDefaultModeAssertion(void);

/// 撤销本客户端所有生效断言，返回是否发出了调用
FOUNDATION_EXPORT BOOL DNDInvalidateAssertions(void);

/// 重新激活指定专注模式，成功返回 YES
FOUNDATION_EXPORT BOOL DNDActivateMode(NSString *modeIdentifier);
