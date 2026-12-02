enum BallType { redYellow, white }

extension BallTypeLabel on BallType {
  String get label {
    switch (this) {
      case BallType.redYellow:
        return '赤・黄ボール';
      case BallType.white:
        return '白ボール';
    }
  }
}
