"""MeteoLab: media mobile delle temperature (esempio)."""

import pandas as pd


def media_mobile(serie: pd.Series, giorni: int = 7) -> pd.Series:
    return serie.rolling(giorni, min_periods=1).mean()
