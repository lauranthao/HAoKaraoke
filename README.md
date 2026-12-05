# HAo K歌

一个人的 K 歌 App：搜歌、伴奏、歌词、边唱边录、混音存本地、回放。

没有登录，没有社交，没有合唱广场，没有曲库服务器。录音只存在手机本地。

## 怎么做

伴奏直接搜来，唱完混音保存成作品。打分以后再加。

## 构建

- 构建走 Codemagic（`codemagic.yaml`：primary 构建加测试，ipa 打包）。
- GitHub Actions 也有 iOS 构建检查（`.github/workflows/ios.yml`）。

## 版本

0.1.0 build 1。
