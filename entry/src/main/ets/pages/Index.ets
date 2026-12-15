import { router } from '@kit.ArkUI';

/**
 * 首页：两个日程同步方案入口。
 *  - 近场：华为手机 → 局域网 HTTP → iPhone 星河桥 18084 → EventKit 写日历
 *  - iCloud：华为手机 → CalDAV 写 iCloud → iPhone 系统日历 自动同步
 */
@Entry
@Component
struct Index {
  @State message: string = '';

  private goNearField(): void {
    router.pushUrl({ url: 'pages/NearField' });
  }

  private goICloud(): void {
    router.pushUrl({ url: 'pages/ICloudSync' });
  }

  build() {
    Column() {
      Text('华为 → iPhone 日程同步')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .margin({ bottom: 6 })
      Text('在华为手机上给 iPhone 的日历加日程，两种方案任选')
        .fontSize(13)
        .fontColor('#888888')
        .margin({ bottom: 28 })
        .width('100%')

      // 近场方案
      Column() {
        Text('方案 B · 近场局域网')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        Text('华为手机在局域网里直接 POST 给 iPhone 上的星河桥，App 用 EventKit 写本机日历。')
          .fontSize(12)
          .fontColor('#666666')
          .margin({ top: 6 })
          .width('100%')
        Text('要求：两台手机同一 WiFi（或华为连 iPhone 热点）；iPhone 端星河桥保持前台；不需要账号、不需要蓝牙。')
          .fontSize(12)
          .fontColor('#999999')
          .margin({ top: 6 })
          .width('100%')
        Button('进入近场同步')
          .width('100%')
          .height(42)
          .margin({ top: 12 })
          .onClick(() => { this.goNearField(); })
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)

      // iCloud 方案
      Column() {
        Text('方案 A · iCloud 中转（远场）')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        Text('华为手机用 Apple ID + App 专用密码，通过 CalDAV 写 iCloud 日历，iPhone 系统日历自动同步。')
          .fontSize(12)
          .fontColor('#666666')
          .margin({ top: 6 })
          .width('100%')
        Text('要求：Apple ID（开双重认证）+ App 专用密码；需要联网；iPhone 端零开发。可同时读 iPhone 日程。')
          .fontSize(12)
          .fontColor('#999999')
          .margin({ top: 6 })
          .width('100%')
        Button('进入 iCloud 同步')
          .width('100%')
          .height(42)
          .margin({ top: 12 })
          .onClick(() => { this.goICloud(); })
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)
      .margin({ top: 14 })
    }
    .width('100%')
    .height('100%')
    .padding(18)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#FFFFFF')
  }
}
