"""Changing one unit into another: "5 km in miles", "72 f to c", "1.5 gb in mb"."""

import re

_KINDS = [
    {"mm": 0.001, "cm": 0.01, "m": 1, "km": 1000, "in": 0.0254, "ft": 0.3048, "yd": 0.9144, "mi": 1609.344},
    {"mg": 1e-6, "g": 0.001, "kg": 1, "oz": 0.028349523125, "lb": 0.45359237, "t": 1000},
    {"ml": 0.001, "l": 1, "tsp": 0.00492892159375, "tbsp": 0.01478676478125, "cup": 0.2365882365, "pt": 0.473176473, "gal": 3.785411784},
    {"b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9, "tb": 1e12, "kib": 2**10, "mib": 2**20, "gib": 2**30, "tib": 2**40},
    {"ms": 0.001, "s": 1, "min": 60, "h": 3600, "day": 86400, "week": 604800},
    {"mph": 0.44704, "kph": 1 / 3.6, "m/s": 1},
]
_ALSO = {"inch": "in", "inches": "in", "foot": "ft", "feet": "ft", "yard": "yd", "yards": "yd", "mile": "mi", "miles": "mi", "meter": "m", "meters": "m",
         "kilometer": "km", "kilometers": "km", "gram": "g", "grams": "g", "kilo": "kg", "kilos": "kg", "kilograms": "kg", "ounce": "oz", "ounces": "oz", "pound": "lb",
         "pounds": "lb", "lbs": "lb", "liter": "l", "liters": "l", "cups": "cup", "pint": "pt", "pints": "pt", "gallon": "gal", "gallons": "gal", "sec": "s", "seconds": "s",
         "second": "s", "minute": "min", "minutes": "min", "hr": "h", "hour": "h", "hours": "h", "days": "day", "weeks": "week", "km/h": "kph", "kmh": "kph", "celsius": "c", "fahrenheit": "f", "kelvin": "k"}


def convert(text):
    found = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)\s*°?([a-z/]+)\s+(?:in|to|as)\s+°?([a-z/]+)\s*", text.casefold())
    if not found:
        return None
    value, start, end = float(found[1]), _ALSO.get(found[2], found[2]), _ALSO.get(found[3], found[3])
    if start in ("c", "f", "k") and end in ("c", "f", "k"):
        kelvin = {"c": value + 273.15, "f": (value + 459.67) * 5 / 9, "k": value}[start]
        return f"{ {'c': kelvin - 273.15, 'f': kelvin * 9 / 5 - 459.67, 'k': kelvin}[end]:.6g}".strip() + f" {'°' if end != 'k' else ''}{end.upper()}"
    for kind in _KINDS:
        if start in kind and end in kind:
            return f"{value * kind[start] / kind[end]:.6g} {end}"
    return None
