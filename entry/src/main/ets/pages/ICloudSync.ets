import { common } from '@kit.AbilityKit';
import { CalDavClient, CalDavAccount, CalDavEvent, CalDavReadResult, CalDavWriteResult, CalDavDiscoverResult } from '../services/CalDavClient';
import { ICloudConfigStore } from '../services/ICloudConfigStore';

/**
 * 方案 A · iCloud CalDAV 同步页面。
 *  - 引导用 Apple ID + App 专用密码配置（跳网页生成 → 粘贴 → 验证 → 保存）
 *  - 写入日程（CalDAV PUT）
 *  - 读取日程（CalDAV REPORT）
 */
@Entry
@Component
struct ICloudSync {
  @State appleId: string = '';
  @State appPassword: string = '';
  @State configured: boolean = false;
  @State calendarName: string = '';
  @State busy: boolean = false;
  @State statusText: string = '';

  // 写入表单
  @State title: string = '';
  @State dateText: string = '';
  @State startTime: string = '18:00';
  @State endTime: string = '20:00';
  @State notes: string = '';
  @State writeResult: string = '';
  @State writeOk: boolean = false;

  // 读取结果
  @State readFrom: string = '';
  @State readTo: string = '';
  @State readResultText: string = '';
  @State events: CalDavEvent[] = [];

  private client: CalDavClient = new CalDavClient();
  private account: CalDavAccount | null = null;

  aboutToAppear(): void {
    const d = new Date();
    const pad = (n: number): string => (n < 10 ? '0' : '') + n;
    const today = d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
    this.dateText = today;
    this.readFrom = today;
    this.readTo = today;
    this.loadSaved();
  }

  private async loadSaved(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const saved = await ICloudConfigStore.load(ctx);
      if (saved) {
        this.account = saved;
        this.appleId = saved.appleId;
        this.calendarName = saved.calendarName;
        this.configured = true;
        this.statusText = '已配置：' + saved.calendarName;
      }
    } catch (e) {
      this.statusText = '读取配置失败';
    }
  }

  /** 打开 Apple 账户网页，让用户生成 App 专用密码。 */
  private openAppleAccount(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      ctx.openLink('https://account.apple.com/account/manage', {
        appLinkingOnly: false,
        parameters: {},
      }).catch((err: Object) => {
        this.statusText = '打开浏览器失败：' + String(err);
      });
    } catch (e) {
      this.statusText = '打开浏览器失败：' + String(e);
    }
  }

  /** 验证 Apple ID + App 专用密码，做服务发现并存本地。 */
  private async onVerifySave(): Promise<void> {
    if (!this.appleId.trim() || !this.appPassword.trim()) {
      this.writeOk = false;
      this.statusText = '请先填 Apple ID 和 App 专用密码';
      return;
    }
    this.busy = true;
    this.statusText = '正在连接 iCloud 做服务发现...';
    const result: CalDavDiscoverResult = await this.client.discover(
      this.appleId.trim(), this.appPassword.trim());
    this.busy = false;
    if (!result.ok) {
      this.statusText = '验证失败：' + result.message;
      return;
    }
    const account: CalDavAccount = {
      appleId: this.appleId.trim(),
      password: this.appPassword.trim(),
      calendarUrl: result.calendarUrl ?? '',
      calendarName: result.calendarName ?? '',
    };
    this.account = account;
    this.calendarName = account.calendarName;
    this.configured = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await ICloudConfigStore.save(ctx, account);
    } catch (e) {
      this.statusText = '验证通过但保存失败：' + String(e);
      return;
    }
    this.statusText = '✓ 验证通过，已保存（日历：' + account.calendarName + '）';
  }

  private async onClear(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await ICloudConfigStore.clear(ctx);
    } catch (e) {
      // ignore
    }
    this.account = null;
    this.configured = false;
    this.appPassword = '';
    this.calendarName = '';
    this.statusText = '已清除 iCloud 配置';
  }

  private buildISO(dateStr: string, timeStr: string): string {
    const d = new Date(dateStr + 'T' + timeStr + ':00');
    if (isNaN(d.getTime())) {
      return '';
    }
    const pad = (n: number): string => (n < 10 ? '0' : '') + n;
    const offsetMinutes = -d.getTimezoneOffset();
    const sign = offsetMinutes >= 0 ? '+' : '-';
    const abs = Math.abs(offsetMinutes);
    const gap = sign + pad(Math.floor(abs / 60)) + ':' + pad(abs % 60);
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
      'T' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds()) + gap;
  }

  private async onWrite(): Promise<void> {
    if (!this.account) {
      this.writeOk = false;
      this.writeResult = '请先在上方验证并保存 iCloud 配置';
      return;
    }
    if (!this.title.trim()) {
      this.writeOk = false;
      this.writeResult = '请先填写日程标题';
      return;
    }
    const start = this.buildISO(this.dateText, this.startTime);
    const end = this.buildISO(this.dateText, this.endTime);
    if (!start || !end) {
      this.writeOk = false;
      this.writeResult = '日期或时间格式不对（日期 2026-12-15，时间 18:00）';
      return;
    }
    if (end <= start) {
      this.writeOk = false;
      this.writeResult = '结束时间必须晚于开始时间';
      return;
    }
    this.busy = true;
    this.writeResult = '';
    const res: CalDavWriteResult = await this.client.writeEvent(
      this.account, this.title.trim(), start, end, this.notes.trim());
    this.busy = false;
    this.writeOk = res.ok;
    this.writeResult = res.ok ? ('✓ ' + res.message) : ('✗ ' + res.message);
  }

  private async onRead(): Promise<void> {
    if (!this.account) {
      this.readResultText = '请先在上方验证并保存 iCloud 配置';
      return;
    }
    const from = this.buildISO(this.readFrom, '00:00');
    const to = this.buildISO(this.readTo, '23:59');
    if (!from || !to) {
      this.readResultText = '日期格式不对（2026-12-15）';
      return;
    }
    this.busy = true;
    this.readResultText = '读取中...';
    const res: CalDavReadResult = await this.client.readEvents(this.account, from, to);
    this.busy = false;
    if (!res.ok) {
      this.readResultText = '✗ ' + res.message;
      return;
    }
    this.events = res.events;
    this.readResultText = '✓ ' + res.message;
  }

  @Builder
  fieldRow(label: string, placeholder: string, value: string, onChange: (v: string) => void) {
    Row() {
      Text(label)
        .width(88)
        .fontSize(14)
        .fontColor('#333333')
      TextInput({ placeholder: placeholder, text: value })
        .layoutWeight(1)
        .onChange(onChange)
    }
    .width('100%')
    .margin({ top: 10 })
  }

  build() {
    Column() {
      Text('iCloud 同步（方案 A）')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .margin({ bottom: 4 })
      Text('华为端经 CalDAV 写 iCloud → iPhone 系统日历自动同步')
        .fontSize(12)
        .fontColor('#888888')
        .margin({ bottom: 10 })
        .width('100%')

      Scroll() {
        Column() {
          // —— 配置 ——
          Column() {
            Text('① iCloud 配置')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .width('100%')

            if (this.configured) {
              Text('已配置：' + this.calendarName)
                .fontSize(13)
                .fontColor('#1A8F3C')
                .width('100%')
                .margin({ top: 8 })
              Button('清除配置')
                .width('100%')
                .height(36)
                .margin({ top: 10 })
                .onClick(() => { this.onClear(); })
            } else {
              Text('需要 Apple ID + App 专用密码（不是登录密码）。下面按钮会打开 Apple 账户网页，点「登录与安全性 → App 专用密码」生成。')
                .fontSize(12)
                .fontColor('#888888')
                .margin({ top: 6 })
                .width('100%')
              Button('去 Apple 账户生成 App 专用密码')
                .width('100%')
                .height(40)
                .margin({ top: 10 })
                .onClick(() => { this.openAppleAccount(); })
              this.fieldRow('Apple ID', 'your@apple.com', this.appleId, (v: string) => { this.appleId = v; })
              this.fieldRow('App 专用密码', 'xxxx-xxxx-xxxx-xxxx', this.appPassword, (v: string) => { this.appPassword = v; })
              Button(this.busy ? '验证中...' : '验证并保存')
                .width('100%')
                .height(40)
                .enabled(!this.busy)
                .margin({ top: 10 })
                .onClick(() => { this.onVerifySave(); })
            }

            if (this.statusText !== '') {
              Text(this.statusText)
                .fontSize(12.5)
                .fontColor(this.statusText.startsWith('✓') ? '#1A8F3C' : '#D93025')
                .margin({ top: 8 })
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#F5F7FA')
          .borderRadius(12)

          // —— 写入 ——
          Column() {
            Text('② 写入日程')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .width('100%')
            this.fieldRow('标题', '例如：吃火锅', this.title, (v: string) => { this.title = v; })
            this.fieldRow('日期', '2026-12-15', this.dateText, (v: string) => { this.dateText = v; })
            Row() {
              Text('时间')
                .width(88)
                .fontSize(14)
                .fontColor('#333333')
              TextInput({ placeholder: '18:00', text: this.startTime })
                .layoutWeight(1)
                .onChange((v: string) => { this.startTime = v; })
              Text('—')
                .fontSize(14)
                .fontColor('#888888')
                .margin({ left: 8, right: 8 })
              TextInput({ placeholder: '20:00', text: this.endTime })
                .layoutWeight(1)
                .onChange((v: string) => { this.endTime = v; })
            }
            .width('100%')
            .margin({ top: 10 })
            this.fieldRow('备注', '可选', this.notes, (v: string) => { this.notes = v; })
            Button(this.busy ? '发送中...' : '写入 iCloud 日历')
              .width('100%')
              .height(42)
              .enabled(!this.busy)
              .margin({ top: 12 })
              .onClick(() => { this.onWrite(); })
            if (this.writeResult !== '') {
              Text(this.writeResult)
                .fontSize(13.5)
                .fontColor(this.writeOk ? '#1A8F3C' : '#D93025')
                .margin({ top: 8 })
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#F5F7FA')
          .borderRadius(12)
          .margin({ top: 12 })

          // —— 读取 ——
          Column() {
            Text('③ 读取 iPhone 日程')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .width('100%')
            Row() {
              Text('从')
                .fontSize(14)
                .fontColor('#333333')
              TextInput({ placeholder: '2026-12-15', text: this.readFrom })
                .layoutWeight(1)
                .onChange((v: string) => { this.readFrom = v; })
              Text('到')
                .fontSize(14)
                .fontColor('#333333')
                .margin({ left: 8, right: 8 })
              TextInput({ placeholder: '2026-12-15', text: this.readTo })
                .layoutWeight(1)
                .onChange((v: string) => { this.readTo = v; })
            }
            .width('100%')
            .margin({ top: 10 })
            Button(this.busy ? '读取中...' : '读取 iCloud 日历')
              .width('100%')
              .height(42)
              .enabled(!this.busy)
              .margin({ top: 12 })
              .onClick(() => { this.onRead(); })
            if (this.readResultText !== '') {
              Text(this.readResultText)
                .fontSize(13)
                .fontColor(this.readResultText.startsWith('✓') ? '#1A8F3C' : '#D93025')
                .margin({ top: 8 })
                .width('100%')
            }
            ForEach(this.events, (ev: CalDavEvent) => {
              Column() {
                Text(ev.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .width('100%')
                Text(ev.start + ' → ' + ev.end)
                  .fontSize(11)
                  .fontColor('#888888')
                  .margin({ top: 2 })
                  .width('100%')
                if (ev.location) {
                  Text('地点：' + ev.location)
                    .fontSize(11)
                    .fontColor('#888888')
                    .width('100%')
                }
                if (ev.notes) {
                  Text(ev.notes)
                    .fontSize(11)
                    .fontColor('#888888')
                    .width('100%')
                }
              }
              .width('100%')
              .padding(10)
              .backgroundColor('#FFFFFF')
              .borderRadius(8)
              .margin({ top: 8 })
            }, (ev: CalDavEvent) => ev.uid)
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#F5F7FA')
          .borderRadius(12)
          .margin({ top: 12 })
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(18)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#FFFFFF')
  }
}
