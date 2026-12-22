let tpCardStorage = new LocalStorage();

@Entry(tpCardStorage)
@Component
struct TokenPlanCard {
  @LocalStorageProp('monthlyUsed') monthlyUsed: string = '--';
  @LocalStorageProp('monthlyRemain') monthlyRemain: string = '--';
  @LocalStorageProp('resetDate') resetDate: string = '加载中…';
  @LocalStorageProp('progressValue') progressValue: number = 0;
  @LocalStorageProp('harnessCount') harnessCount: number = 0;
  @LocalStorageProp('updateTime') updateTime: string = '';
  @LocalStorageProp('refreshTips') refreshTips: string = '点击刷新';
  @LocalStorageProp('refreshed') refreshed: string = '0';
  @LocalStorageProp('alertText') alertText: string = '';
  @LocalStorageProp('creditsText') creditsText: string = '';

  build() {
    Column() {
      Row() {
        Text('Token Plan')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1A1A1A')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.alertText !== '' ? this.alertText : this.refreshTips)
          .fontSize(this.alertText !== '' ? 11 : 10)
          .fontWeight(this.alertText !== '' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.alertText !== '' ? '#E54D42' : '#8A8A8A')
          .maxLines(1)
      }
      .width('100%')

      Row() {
        Text(this.monthlyUsed)
          .fontSize(32)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.progressValue >= 90 ? '#E54D42' : '#2B6CB0')
        Text('已用')
          .fontSize(11)
          .fontColor('#666666')
          .margin({ left: 4, bottom: 5 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: 2 })

      Progress({ value: this.progressValue, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(5)
        .color(this.progressValue >= 90 ? '#E54D42' : '#2B6CB0')
        .backgroundColor('#E6ECF5')
        .margin({ top: 4 })

      Text(this.creditsText !== '' ? this.creditsText : 'Credits -- / --')
        .fontSize(10)
        .fontColor('#555555')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 4 })

      Row() {
        Text(`剩余 ${this.monthlyRemain}`)
          .fontSize(11)
          .fontColor('#444444')
          .maxLines(1)
        Blank()
        Text(this.resetDate)
          .fontSize(10)
          .fontColor('#8A8A8A')
          .maxLines(1)
      }
      .width('100%')
      .margin({ top: 4 })

      Row() {
        Text(`Harness ${this.harnessCount} 项`)
          .fontSize(10)
          .fontColor('#666666')
          .maxLines(1)
        Blank()
        Text(this.updateTime !== '' ? `更新于 ${this.updateTime}` : '')
          .fontSize(10)
          .fontColor('#999999')
          .maxLines(1)
      }
      .width('100%')
      .margin({ top: 2 })
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#33FFFFFF')
    .backdropBlur(30)
    .onClick(() => {
      postCardAction(this, {
        action: 'message',
        params: {
          action: 'refresh'
        }
      });
    })
  }
}
