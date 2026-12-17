"""Months in the Gregorian calendar (AD) or Bikram Sambat (BS), the calendar shops in Nepal count
their months in. A month is named by its first day as a Gregorian date, so the same date sums work
for both; its key is "YYYY-MM" in its own calendar ("2083-09" is Poush 2083)."""

import calendar as gregorian
from datetime import date, timedelta
from typing import Literal

import nepali_datetime

Calendar = Literal["ad", "bs"]


def month_start(day: date, cal: Calendar) -> date:
    if cal == "bs":
        bs = nepali_datetime.date.from_datetime_date(day)
        return nepali_datetime.date(bs.year, bs.month, 1).to_datetime_date()
    return day.replace(day=1)


def add_months(start: date, n: int, cal: Calendar) -> date:
    """The first day of the month n months after the one starting on `start`."""
    if cal == "bs":
        bs = nepali_datetime.date.from_datetime_date(start)
        month = bs.month - 1 + n
        return nepali_datetime.date(bs.year + month // 12, month % 12 + 1, 1).to_datetime_date()
    month = start.month - 1 + n
    return date(start.year + month // 12, month % 12 + 1, 1)


def days_in(start: date, cal: Calendar) -> int:
    return (add_months(start, 1, cal) - start).days if cal == "bs" else gregorian.monthrange(start.year, start.month)[1]


def key(start: date, cal: Calendar) -> str:
    if cal == "bs":
        bs = nepali_datetime.date.from_datetime_date(start)
        return f"{bs.year:04d}-{bs.month:02d}"
    return start.strftime("%Y-%m")


def day_of_month(day: date, cal: Calendar) -> int:
    return (day - month_start(day, cal)).days + 1


def same_days_last_month(today: date, cal: Calendar) -> tuple[date, date]:
    """Last month from its first day up to the same day number as today (or its last day)."""
    start = month_start(today, cal)
    last = add_months(start, -1, cal)
    upto = min(day_of_month(today, cal), days_in(last, cal))
    return last, last + timedelta(days=upto)
