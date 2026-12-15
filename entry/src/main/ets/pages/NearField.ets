import { common } from '@kit.AbilityKit';
import { CalendarBridgeClient, CalendarEventPayload, CalendarSendResult, NearFieldEvent, NearFieldReadResult } from '../services/CalendarBridgeClient';
import { AsrManager } from '../services/AsrManager';
import { VoiceScheduleParser, DeepSeekConfigStore, ScheduleDraft, ParseResult } from '../services/VoiceScheduleParser';
import { LocalCalendarSync, SyncSummary } from '../services/LocalCalendarSync';
import { SyncConfigStore, AutoSyncConfig } from '../services/SyncConfigStore';

@Entry
@Component
export struct NearField {
  @State ip: string = '172.20.10.1';
  @State title: string = '';
  @State dateText: string = '';
  @State startTime: string = '18:00';
  @State endTime: string = '20:00';
  @State notes: string = '';
  @State location: string = '';
  @State calendarName: string = '';
  @State reminderText: string = '';
  @State recurrenceText: string = '';
  @State sending: boolean = false;
  // —— 修改 / 删除 ——
  @State editingUid: string = '';
  @State isEditing: boolean = false;
  @State confirmDeleteUid: string = '';
  @State pingState: string = '';
  @State resultText: string = '';
  @State resultOk: boolean = false;

  // 拉取 iPhone 日程
  @State readFrom: string = '';
  @State readTo: string = '';
  @State reading: boolean = false;
  @State readText: string = '';
  @State readOk: boolean = true;
  @State events: NearFieldEvent[] = [];

  // —— AI 语音填写 ——
  @State apiKey: string = '';
  @State voiceText: string = '';
  @State listening: boolean = false;
  @State aiStatus: string = '';
  @State aiBusy: boolean = false;
  @State asrDebug: string = '';

  // —— 苹果 → 华为日历同步 ——
  @State autoSync: boolean = false;
  @State syncIntervalMin: number = 15;
  @State syncing: boolean = false;
  @State syncText: string = '';
  @State lastSyncText: string = '';
  private localSync: LocalCalendarSync = new LocalCalendarSync();
  private syncTimer: number = -1;

  private client: CalendarBridgeClient = new CalendarBridgeClient();
  private asr: AsrManager = new AsrManager();
  private parser: VoiceScheduleParser = new VoiceScheduleParser('');

  aboutToAppear(): void {
    this.dateText = this.todayText();
    this.readFrom = this.todayText();
    this.readTo = this.todayText();
    // 回调：识别文字 → voiceText（输入框用 $$ 双向绑定，界面自动刷新）
    this.asr.onText = (text: string, isLast: boolean): void => {
      this.voiceText = text;
      if (isLast) {
        this.aiStatus = '识别完成，可点「AI 解析填表」';
      }
    };
    this.asr.onStatus = (text: string): void => {
      this.aiStatus = text;
      this.listening = this.asr.isListening();
    };
    // 诊断：把每次回调的原始信息显示出来，便于定位"结果为空"
    this.asr.onDebug = (text: string): void => {
      this.asrDebug = text;
    };
    // 载入已保存的 API Key
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    DeepSeekConfigStore.loadApiKey(ctx).then((key: string) => {
      if (key.length > 0) {
        this.apiKey = key;
        this.parser.setApiKey(key);
      }
    });
    // 载入自动同步配置，若开启则启动前台定时器
    SyncConfigStore.load(ctx).then((cfg: AutoSyncConfig | null) => {
      if (cfg) {
        this.autoSync = cfg.enabled;
        this.syncIntervalMin = cfg.intervalMin;
        this.lastSyncText = cfg.lastSyncText;
        if (cfg.enabled) {
          this.startSyncTimer();
        }
      }
    });
  }

  aboutToDisappear(): void {
    this.asr.release();
    this.stopSyncTimer();
  }

  private todayText(): string {
    const d = new Date();
    const pad = (n: number): string => (n < 10 ? '0' : '') + n;
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
  }

  /** 把中文重复词转成 iOS 端约定的英文枚举；无法识别时返回空（不重复）。 */
  private recurrenceCode(cn: string): string {
    const v = cn.trim();
    if (v.length === 0) { return ''; }
    if (v.indexOf('每天') >= 0 || v.indexOf('每日') >= 0) { return 'daily'; }
    if (v.indexOf('每两周') >= 0 || v.indexOf('隔周') >= 0 || v.indexOf('双周') >= 0) { return 'biweekly'; }
    if (v.indexOf('每周') >= 0) { return 'weekly'; }
    if (v.indexOf('每月') >= 0) { return 'monthly'; }
    if (v.indexOf('每年') >= 0) { return 'yearly'; }
    // 用户直接填了英文枚举
    const lower = v.toLowerCase();
    if (lower === 'daily' || lower === 'weekly' || lower === 'biweekly' ||
        lower === 'monthly' || lower === 'yearly') {
      return lower;
    }
    return '';
  }

  /** 把 dateText + startTime 组合成带本地时区偏移的 ISO8601。 */
  private buildISO(dateStr: string, timeStr: string): string {
    const d = new Date(dateStr + 'T' + timeStr + ':00');
    if (isNaN(d.getTime())) {
      return '';
    }
    return CalendarBridgeClient.toISOStringLocal(d);
  }

  private async onPing(): Promise<void> {
    this.pingState = '检测中...';
    const ok = await this.client.ping(this.ip);
    this.pingState = ok ? '✓ iPhone 18084 可达' : '✗ 连不上，检查 IP / 同一 WiFi / 日程功能是否开启';
  }

  private async onRead(): Promise<void> {
    const from = this.buildISO(this.readFrom, '00:00');
    const to = this.buildISO(this.readTo, '23:59');
    if (!from || !to) {
      this.readOk = false;
      this.readText = '日期格式不对（2026-12-15）';
      return;
    }
    this.reading = true;
    this.readText = '读取中...';
    const res: NearFieldReadResult = await this.client.fetchEvents(this.ip, from, to);
    this.reading = false;
    this.readOk = res.ok;
    this.readText = res.ok ? ('✓ ' + res.message) : ('✗ ' + res.message);
    this.events = res.ok ? res.events : [];
  }

  // ———— 苹果 → 华为日历同步 ————

  /** 启动前台周期定时器（切后台会被系统冻结，仅前台可靠）。 */
  private startSyncTimer(): void {
    this.stopSyncTimer();
    const ms = Math.max(1, this.syncIntervalMin) * 60 * 1000;
    this.syncTimer = setInterval(() => {
      this.doSync(false);
    }, ms);
  }

  private stopSyncTimer(): void {
    if (this.syncTimer >= 0) {
      clearInterval(this.syncTimer);
      this.syncTimer = -1;
    }
  }

  /** 自动同步开关切换：保存配置并启停定时器。 */
  private onToggleAutoSync(): void {
    this.autoSync = !this.autoSync;
    if (this.autoSync) {
      this.startSyncTimer();
    } else {
      this.stopSyncTimer();
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    SyncConfigStore.save(ctx, {
      enabled: this.autoSync,
      intervalMin: this.syncIntervalMin,
      lastSyncText: this.lastSyncText
    });
  }

  /** 修改周期：保存并重启定时器。 */
  private onIntervalChange(v: string): void {
    const n = Number(v);
    if (!isNaN(n) && n >= 1) {
      this.syncIntervalMin = Math.floor(n);
      if (this.autoSync) { this.startSyncTimer(); }
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      SyncConfigStore.save(ctx, {
        enabled: this.autoSync,
        intervalMin: this.syncIntervalMin,
        lastSyncText: this.lastSyncText
      });
    }
  }

  /**
   * 执行一次同步：拉取 iPhone 近 N 天日程 → 写入华为系统默认日历。
   * @param manual 是否用户手动触发（手动会把详细结果写进 syncText）
   */
  private async doSync(manual: boolean): Promise<void> {
    if (this.syncing) { return; }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;

    // 1. 日历权限
    const granted = await this.localSync.requestPermission(ctx);
    if (!granted) {
      if (manual) { this.syncText = '✗ 未授权日历读写权限'; }
      return;
    }

    this.syncing = true;
    if (manual) { this.syncText = '同步中...'; }

    // 2. 拉取窗口：从今天往前 1 天到往后 30 天
    const d = new Date();
    const pad = (n: number): string => (n < 10 ? '0' : '') + n;
    const fmt = (date: Date): string =>
      date.getFullYear() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate());
    const fromDate = new Date(d.getTime() - 1 * 24 * 3600 * 1000);
    const toDate = new Date(d.getTime() + 30 * 24 * 3600 * 1000);
    const from = this.buildISO(fmt(fromDate), '00:00');
    const to = this.buildISO(fmt(toDate), '23:59');

    const res: NearFieldReadResult = await this.client.fetchEvents(this.ip, from, to);
    if (!res.ok) {
      this.syncing = false;
      if (manual) { this.syncText = '✗ 拉取 iPhone 失败：' + res.message; }
      return;
    }

    // 3. 写入本机日历
    const summary: SyncSummary = await this.localSync.syncEvents(ctx, res.events);
    this.syncing = false;
    const now = new Date();
    const stamp = pad(now.getHours()) + ':' + pad(now.getMinutes());
    this.lastSyncText = stamp + ' ' + summary.message;
    if (manual) {
      this.syncText = (summary.ok ? '✓ ' : '⚠ ') + summary.message;
    }
    SyncConfigStore.save(ctx, {
      enabled: this.autoSync,
      intervalMin: this.syncIntervalMin,
      lastSyncText: this.lastSyncText
    });
  }

  /** 从表单组装 payload 并校验；失败返回 null 并把原因写进 resultText。 */
  private buildPayload(): CalendarEventPayload | null {
    if (!this.title.trim()) {
      this.resultOk = false;
      this.resultText = '请先填写日程标题';
      return null;
    }
    const start = this.buildISO(this.dateText, this.startTime);
    const end = this.buildISO(this.dateText, this.endTime);
    if (!start || !end) {
      this.resultOk = false;
      this.resultText = '日期或时间格式不对，请用 2026-12-15 和 18:00 这种格式';
      return null;
    }
    if (end <= start) {
      this.resultOk = false;
      this.resultText = '结束时间必须晚于开始时间';
      return null;
    }

    const event: CalendarEventPayload = {
      title: this.title.trim(),
      start: start,
      end: end,
    };
    if (this.notes.trim()) event.notes = this.notes.trim();
    if (this.location.trim()) event.location = this.location.trim();
    if (this.calendarName.trim()) event.calendarName = this.calendarName.trim();
    const minutes = Number(this.reminderText.trim());
    if (!isNaN(minutes) && minutes > 0) {
      event.reminderMinutes = Math.floor(minutes);
    }
    const recur = this.recurrenceCode(this.recurrenceText);
    if (recur.length > 0) {
      event.recurrence = recur;
    }
    return event;
  }

  /** 新建提交；若处于修改模式则走修改接口。 */
  private async onSend(): Promise<void> {
    const event = this.buildPayload();
    if (!event) { return; }

    this.sending = true;
    this.resultText = '';
    let res: CalendarSendResult;
    if (this.isEditing && this.editingUid.length > 0) {
      event.uid = this.editingUid;
      res = await this.client.updateEvent(this.ip, event);
      this.resultText = (res.ok ? '✓ 已修改 iPhone 日程：' : '✗ 修改失败（HTTP ' + res.code + '）：') + res.message;
    } else {
      res = await this.client.sendEvent(this.ip, event);
      this.resultText = (res.ok ? '✓ 已写入 iPhone 日历：' : '✗ 写入失败（HTTP ' + res.code + '）：') + res.message;
    }
    this.sending = false;
    this.resultOk = res.ok;
    if (res.ok && this.isEditing) {
      this.exitEditMode();
    }
  }

  /** 点「修改」：把某条日程的字段回填到表单，进入修改模式。 */
  private startEdit(ev: NearFieldEvent): void {
    this.editingUid = ev.uid;
    this.isEditing = true;
    this.confirmDeleteUid = '';
    this.title = ev.title;
    this.location = ev.location;
    this.notes = ev.notes;
    this.calendarName = ev.calendar;
    this.reminderText = ev.reminderMinutes > 0 ? String(ev.reminderMinutes) : '';
    this.recurrenceText = this.recurrenceCN(ev.recurrence);
    // ISO8601 形如 2026-12-15T18:00:00+08:00，取前 10 位日期、11~15 位时间
    if (ev.start.length >= 16) {
      this.dateText = ev.start.substring(0, 10);
      this.startTime = ev.start.substring(11, 16);
    }
    if (ev.end.length >= 16) {
      this.endTime = ev.end.substring(11, 16);
    }
    this.resultOk = true;
    this.resultText = '已进入修改模式：改完表单后点「保存修改」';
  }

  private exitEditMode(): void {
    this.isEditing = false;
    this.editingUid = '';
    this.confirmDeleteUid = '';
  }

  /** 点「删除」：第一次点设为待确认，第二次点同一条才真正删除。 */
  private async onDelete(ev: NearFieldEvent): Promise<void> {
    if (this.confirmDeleteUid !== ev.uid) {
      this.confirmDeleteUid = ev.uid;
      this.resultOk = true;
      this.resultText = '再点一次「删除」确认删除：' + ev.title;
      return;
    }
    this.confirmDeleteUid = '';
    this.sending = true;
    this.resultText = '';
    const res: CalendarSendResult = await this.client.deleteEvent(this.ip, ev.uid);
    this.sending = false;
    this.resultOk = res.ok;
    this.resultText = (res.ok ? '✓ ' : '✗ 删除失败（HTTP ' + res.code + '）：') + res.message;
    if (res.ok && this.isEditing && this.editingUid === ev.uid) {
      this.exitEditMode();
    }
    // 删除成功后重新拉一次列表
    if (res.ok) {
      this.onRead();
    }
  }

  /** 保存 DeepSeek API Key 到本机。 */
  private async onSaveKey(): Promise<void> {
    if (!this.apiKey.trim()) {
      this.aiStatus = '请先填入 API Key';
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DeepSeekConfigStore.saveApiKey(ctx, this.apiKey);
    this.parser.setApiKey(this.apiKey);
    this.aiStatus = '✓ API Key 已保存到本机';
  }

  /** 开始 / 停止语音识别。 */
  private async onToggleListen(): Promise<void> {
    if (this.asr.isListening()) {
      this.asr.stop();
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const granted: boolean = await this.asr.requestPermission(ctx);
    if (!granted) {
      return;
    }
    await this.asr.start();
  }

  /** 把识别出的文字交给大模型解析，把结果填进表单槽（保留人工确认）。 */
  private async onParseVoice(): Promise<void> {
    if (!this.apiKey.trim()) {
      this.aiStatus = '请先在下方填入并保存 DeepSeek API Key';
      return;
    }
    if (!this.voiceText.trim()) {
      this.aiStatus = '请先说话或手动输入一句日程描述';
      return;
    }
    this.aiBusy = true;
    this.aiStatus = 'AI 解析中...';
    this.parser.setApiKey(this.apiKey);
    // 基准必须用系统真实当天：dateText 会被上次填表改写（如上次填成明天），
    // 拿它当"今天"会把本次的"今天"算成明天。todayText() 每次取实时系统日期。
    const res: ParseResult = await this.parser.parse(this.voiceText, this.todayText());
    this.aiBusy = false;
    if (!res.ok || !res.draft) {
      this.aiStatus = '✗ ' + res.message;
      return;
    }
    const draft: ScheduleDraft = res.draft;
    // 全量覆盖：每次语音都当作一条全新日程，先清空再填，避免上一句的字段残留。
    // （早期是"只覆盖非空"，导致上一句的提醒/重复/时间被带到下一句。）
    this.title = draft.title;
    this.dateText = draft.date;
    this.startTime = draft.startTime;
    this.endTime = draft.endTime;
    this.location = draft.location;
    this.notes = draft.notes;
    this.calendarName = draft.calendarName;
    this.reminderText = draft.reminderMinutes > 0 ? String(draft.reminderMinutes) : '';
    this.recurrenceText = draft.recurrence;
    // end 早于 start（或模型没给结束时间）时按 1 小时兜底，避免发送按钮校验不过
    if (this.startTime.length > 0 && this.endTime <= this.startTime) {
      this.endTime = this.plusOneHour(this.startTime);
    }
    // 语音填的是新日程，退出可能残留的修改态，避免带着旧 uid 覆盖原日程
    this.isEditing = false;
    this.editingUid = '';
    const intentText = draft.intent === 'create' ? '' : ('（意图：' + draft.intent + '，暂仅支持新建）');
    this.aiStatus = '✓ 已填表，请核对：' + draft.title +
      (draft.timeRaw.length > 0 ? '（' + draft.timeRaw + '）' : '') + intentText;
  }

  /** 把 iOS 回传的英文重复枚举转成中文显示。 */
  private recurrenceCN(code: string): string {
    if (code === 'daily') { return '每天'; }
    if (code === 'weekly') { return '每周'; }
    if (code === 'biweekly') { return '每两周'; }
    if (code === 'monthly') { return '每月'; }
    if (code === 'yearly') { return '每年'; }
    return code;
  }

  /** HH:mm 加一小时，跨天按 23:59 兜底。 */
  private plusOneHour(hhmm: string): string {
    const parts: string[] = hhmm.split(':');
    if (parts.length !== 2) {
      return hhmm;
    }
    const h: number = Number(parts[0]);
    const m: string = parts[1];
    if (isNaN(h)) {
      return hhmm;
    }
    const nh: number = h + 1;
    if (nh >= 24) {
      return '23:59';
    }
    return (nh < 10 ? '0' : '') + nh + ':' + m;
  }

  @Builder
  fieldRow(label: string, placeholder: string, value: string, onChange: (v: string) => void) {
    Row() {
      Text(label)
        .width(84)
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
    Scroll() {
      Column() {
      Text('华为 → iPhone 日程同步')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .margin({ bottom: 4 })
      Text('华为端调用 iPhone 星河桥的 18084 端口，用 EventKit 写入本机日历')
        .fontSize(12)
        .fontColor('#888888')
        .margin({ bottom: 12 })
        .width('100%')

      // —— 连接 ——
      Column() {
        Text('① 连接 iPhone')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        this.fieldRow('iPhone IP', '172.20.10.1 或 http://IP:18084', this.ip, (v: string) => { this.ip = v; })
        Button(this.pingState === '' ? '测试连接' : '重新测试')
          .width('100%')
          .height(38)
          .margin({ top: 10 })
          .onClick(() => { this.onPing(); })
        if (this.pingState !== '') {
          Text(this.pingState)
            .fontSize(13)
            .fontColor(this.pingState.startsWith('✓') ? '#1A8F3C' : '#D93025')
            .margin({ top: 6 })
            .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)

      // —— AI 语音填写 ——
      Column() {
        Text('② AI 语音填写（可选）')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        Text('说一句“明天下午三点和小张在星巴克开会”，AI 会自动填好下面的表单')
          .fontSize(11.5)
          .fontColor('#888888')
          .width('100%')
          .margin({ top: 4 })

        this.fieldRow('API Key', 'DeepSeek sk-...', this.apiKey, (v: string) => { this.apiKey = v; })
        Button('保存 API Key')
          .width('100%')
          .height(32)
          .margin({ top: 8 })
          .onClick(() => { this.onSaveKey(); })

        Button(this.listening ? '■ 停止并识别' : '● 按住说话 / 点此开始')
          .width('100%')
          .height(42)
          .margin({ top: 12 })
          .backgroundColor(this.listening ? '#D93025' : '#0A59F7')
          .enabled(!this.aiBusy)
          .onClick(() => { this.onToggleListen(); })

        TextInput({ placeholder: '识别结果 / 也可手动输入一句话', text: $$this.voiceText })
          .width('100%')
          .height(64)
          .margin({ top: 10 })

        if (this.asrDebug !== '') {
          Text('识别回调：' + this.asrDebug)
            .fontSize(10.5)
            .fontColor('#999999')
            .width('100%')
            .margin({ top: 4 })
        }

        Button(this.aiBusy ? '解析中...' : 'AI 解析并填表')
          .width('100%')
          .height(42)
          .margin({ top: 10 })
          .enabled(!this.aiBusy)
          .onClick(() => { this.onParseVoice(); })

        if (this.aiStatus !== '') {
          Text(this.aiStatus)
            .fontSize(12.5)
            .fontColor(this.aiStatus.startsWith('✗') ? '#D93025' : '#1A8F3C')
            .width('100%')
            .margin({ top: 8 })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)
      .margin({ top: 12 })

      // —— 日程内容 ——
      Column() {
        Text('③ 填写日程（可手动修改）')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        // 以下字段用 $$ 双向绑定：AI 解析填表改 @State 后输入框会自动刷新
        Row() {
          Text('标题')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '例如：吃火锅', text: $$this.title })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('日期')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '2026-12-15', text: $$this.dateText })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('时间')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '18:00', text: $$this.startTime })
            .layoutWeight(1)
          Text('—')
            .fontSize(14)
            .fontColor('#888888')
            .margin({ left: 8, right: 8 })
          TextInput({ placeholder: '20:00', text: $$this.endTime })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('备注')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '可选', text: $$this.notes })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('地点')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '可选', text: $$this.location })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('日历名')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '可选，默认日历', text: $$this.calendarName })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('提前提醒')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '分钟，如 15；留空不提醒', text: $$this.reminderText })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
        Row() {
          Text('重复')
            .width(84)
            .fontSize(14)
            .fontColor('#333333')
          TextInput({ placeholder: '每天/每周/每两周/每月/每年；留空不重复', text: $$this.recurrenceText })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)
      .margin({ top: 12 })

      // —— 发送 / 修改 ——
      if (this.isEditing) {
        Text('修改模式：正在修改「' + this.editingUid.slice(0, 12) + '…」，改完点保存')
          .fontSize(12)
          .fontColor('#B26A00')
          .width('100%')
          .margin({ top: 12 })
      }
      Button(this.sending ? '提交中...' : (this.isEditing ? '保存修改到 iPhone 日历' : '发送到 iPhone 日历'))
        .width('100%')
        .height(46)
        .enabled(!this.sending)
        .margin({ top: 14 })
        .onClick(() => { this.onSend(); })
      if (this.isEditing) {
        Button('取消修改')
          .width('100%')
          .height(36)
          .margin({ top: 8 })
          .onClick(() => {
            this.exitEditMode();
            this.resultText = '';
          })
      }

      if (this.resultText !== '') {
        Text(this.resultText)
          .fontSize(14)
          .fontColor(this.resultOk ? '#1A8F3C' : '#D93025')
          .margin({ top: 10 })
          .width('100%')
      }

      // —— 拉取 ——
      Column() {
        Text('④ 拉取 iPhone 日程')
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
        Button(this.reading ? '读取中...' : '读取 iPhone 日历')
          .width('100%')
          .height(42)
          .enabled(!this.reading)
          .margin({ top: 12 })
          .onClick(() => { this.onRead(); })
        if (this.readText !== '') {
          Text(this.readText)
            .fontSize(13)
            .fontColor(this.readOk ? '#1A8F3C' : '#D93025')
            .margin({ top: 8 })
            .width('100%')
        }
        ForEach(this.events, (ev: NearFieldEvent) => {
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
            if (ev.calendar) {
              Text('日历：' + ev.calendar)
                .fontSize(10.5)
                .fontColor('#AAAAAA')
                .width('100%')
            }
            if (ev.reminderMinutes > 0 || ev.recurrence.length > 0) {
              Text('提醒/重复：' + (ev.reminderMinutes > 0 ? ('提前' + ev.reminderMinutes + '分钟') : '无') +
                ' / ' + (ev.recurrence.length > 0 ? this.recurrenceCN(ev.recurrence) : '不重复'))
                .fontSize(10.5)
                .fontColor('#AAAAAA')
                .width('100%')
            }
            Row() {
              Button('修改')
                .fontSize(12)
                .height(30)
                .layoutWeight(1)
                .onClick(() => { this.startEdit(ev); })
              Button(this.confirmDeleteUid === ev.uid ? '再点确认删除' : '删除')
                .fontSize(12)
                .height(30)
                .layoutWeight(1)
                .margin({ left: 8 })
                .backgroundColor(this.confirmDeleteUid === ev.uid ? '#D93025' : '#888888')
                .onClick(() => { this.onDelete(ev); })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .width('100%')
          .padding(10)
          .backgroundColor('#FFFFFF')
          .borderRadius(8)
          .margin({ top: 8 })
        }, (ev: NearFieldEvent) => ev.uid)
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)
      .margin({ top: 12 })

      // —— 苹果 → 华为日历同步 ——
      Column() {
        Text('⑤ 同步 iPhone 日程到华为日历')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        Text('拉取 iPhone 近期日程，写入本机系统日历。用 uid 做标记，重复同步只更新、不会重复新建。')
          .fontSize(11)
          .fontColor('#888888')
          .width('100%')
          .margin({ top: 4 })

        Row() {
          Text('自动同步')
            .fontSize(14)
            .fontColor('#333333')
          Toggle({ type: ToggleType.Switch, isOn: this.autoSync })
            .margin({ left: 8 })
            .onChange((on: boolean) => { this.onToggleAutoSync(); })
        }
        .width('100%')
        .margin({ top: 12 })

        Row() {
          Text('周期(分钟)')
            .fontSize(13)
            .fontColor('#333333')
            .width(90)
          TextInput({ placeholder: '15', text: this.syncIntervalMin.toString() })
            .layoutWeight(1)
            .type(InputType.Number)
            .onChange((v: string) => { this.onIntervalChange(v); })
        }
        .width('100%')
        .margin({ top: 8 })

        Button(this.syncing ? '同步中...' : '立即同步到华为日历')
          .width('100%')
          .height(42)
          .enabled(!this.syncing)
          .margin({ top: 12 })
          .onClick(() => { this.doSync(true); })

        if (this.lastSyncText !== '') {
          Text('上次：' + this.lastSyncText)
            .fontSize(11)
            .fontColor('#AAAAAA')
            .width('100%')
            .margin({ top: 6 })
        }
        if (this.syncText !== '') {
          Text(this.syncText)
            .fontSize(13)
            .fontColor('#1A8F3C')
            .width('100%')
            .margin({ top: 6 })
        }
        Text('说明：自动同步仅在本页处于前台时可靠；切到后台会被系统冻结，周期不保证准时。')
          .fontSize(10.5)
          .fontColor('#BBBBBB')
          .width('100%')
          .margin({ top: 8 })
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#F5F7FA')
      .borderRadius(12)
      .margin({ top: 12 })
      }
      .width('100%')
      .padding(18)
      .alignItems(HorizontalAlign.Start)
      .backgroundColor('#FFFFFF')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#FFFFFF')
    .scrollBar(BarState.Auto)
  }
}
