"""Lifting shell functions out of a script, to run them on their own against fixtures."""


def lift(source, first, last=None):
    """From the text `first` through the closing brace of the first function that starts at
    `first`, or at `last` when given."""
    start = source.index(first)
    return source[start:source.index('\n}\n', source.index(last) if last else start) + 3]


def function(source, name):
    """The shell function `name`, whole."""
    return lift(source, f'{name}() {{')
