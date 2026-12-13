from backend.validation import evaluate


def test_reference_matching():
    result = evaluate(
        [
            dict(sent="a", received="b", completed="1", hr="71", hr_ref="69"),
            dict(sent="b", received="b", completed="0"),
            dict(received="alien"),
        ]
    )
    assert result["delivery"] == dict(sent=2, matched=1, pct=50)
    assert result["hr"]["mae"] == 2
    assert result["usability"]["pct"] == 50
