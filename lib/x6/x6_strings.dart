/// X6 Chat user-facing copy, in one place (Chinese only for now; moving it
/// to the app's ARB files for every locale is a later step).
library;

import 'x6_flags.dart';

abstract final class X6Strings {
  // Sign-in screen
  static const welcome = '欢迎使用 $x6AppName';
  static const loginIntro = '登录国内 X6 账号后，会自动获取模型、配置好 X6 供应商并选好默认对话模型。';
  static const loginButton = '登录';
  static const cancel = '取消';
  static const notNow = '暂不登录';
  static const aboutUpstream =
      '基于 Kelivo（AGPL-3.0）· github.com/Chevey339/kelivo';
  static const basedOnKelivo = '$x6AppName 基于开源项目 Kelivo（AGPL-3.0）';

  static const tabSms = '短信登录';
  static const tabEmail = '邮箱登录';
  static const phoneLabel = '手机号';
  static const phoneHint = '11 位中国大陆手机号';
  static const smsCodeLabel = '验证码';
  static const smsCodeHint = '6 位短信验证码';
  static const sendSms = '获取验证码';
  static String sendSmsWait(int seconds) => '${seconds}s';
  static const emailLabel = '邮箱';
  static const passwordLabel = '密码';
  static const totpTitle = '二次验证';
  static const totpHint = '请输入身份验证器中的 6 位验证码';
  static const totpLabel = '动态码';
  static const totpSubmit = '验证并登录';
  static const backendMode =
      '当前站点处于后台模式，仅管理员可登录，客户端暂时无法使用。';
  static const smsDisabled = '短信登录暂未开放，请使用邮箱登录。';
  static const phoneInvalid = '请输入正确的 11 位中国大陆手机号';
  static const captchaTitle = '人机验证';
  static const captchaHint = '请按上方顺序依次点击图中的图标';
  static const captchaRefresh = '换一题';
  static const captchaReset = '重选';
  static const captchaFailed = '人机验证未通过，请重试。';
  static const captchaLoadFailed = '人机验证加载失败，请重试。';

  // Sign-in progress (X6Service.status)
  static const statusOpening = '正在登录…';
  static const statusToken = '正在登录…';
  static const statusDeviceKey = '正在获取设备密钥…';
  static const statusSyncing = '正在同步模型…';
  static const statusBootstrap = '正在开通本机密钥并导入模型…';

  // Sign-in / session errors
  static const busyLogin = '正在登录，请稍候。';
  static const notSignedIn = '尚未登录 X6。';
  static const sessionExpired = '会话已失效，请重新登录。';
  static const emptyCatalog = '模型目录为空，已保留上一份列表。';
  static const syncAbandoned = '已退出或重新登录，本次模型同步已放弃。';
  static const loginCancelled = '已取消登录。';
  static const loginTimeout = '登录超时，请重试。';
  static const loginFailed = '登录失败，请检查网络后重试。';
  static const syncFailedAfterLogin = '已登录，但模型同步失败。可稍后在「X6 账号」页点「刷新模型与余额」重试。';

  // Account page
  static const accountTitle = 'X6 账号';
  static const status = '状态';
  static const signedIn = '已登录';
  static const signedOut = '未登录';
  static const account = '账号';
  static const plan = '套餐';
  static const balance = '余额';
  static const loading = '加载中…';
  static const balanceUnavailable = '余额暂时无法获取';
  static String remaining(String p) => '剩余 $p';
  static const subscriptionExpires = '订阅到期';
  static const deviceKey = '设备密钥';
  static const deviceKeyIssued = '已获取';
  static const signedInAt = '登录时间';
  static const modelCount = '模型数';
  static const modelsSyncedAt = '模型同步';
  static const rulesRevision = '规则版本';
  static const rulesNotLoaded = '未加载';
  static const rulesBundled = '内置';
  static const rulesCached = '已缓存';
  static const rulesOnline = '在线';
  static const refreshModels = '刷新模型与余额';
  static const refreshModelsHint = '重新获取模型列表、余额与订阅，并按规则配置';
  static String modelsSynced(int n) => '已同步 $n 个模型';
  static const checkRules = '检查规则更新';
  static const rulesUpToDate = '规则已是最新';
  static String rulesUpdated(String revision) => '已更新规则 $revision 并重新配置模型';
  static const rulesCheckFailed = '检查规则更新失败';
  static const logout = '退出登录';
  static const logoutConfirmTitle = '退出 X6 登录？';
  static const logoutConfirmBody = '退出后将停用本机密钥并清除登录状态，重新登录即可恢复。';
  static const loggedOut = '已退出 X6';
}
