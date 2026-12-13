import pytest


def test_public_topics_are_available_without_login(client):
    response = client.get("/api/topics")
    assert response.status_code == 200
    assert response.get_json()[0]["id"] == "docker"
    assert response.get_json()[0]["video_url"] is None


def test_public_quiz_never_leaks_correct_answer(client):
    response = client.get("/api/quiz/docker")
    assert response.status_code == 200
    payload = response.get_json()
    assert payload["quiz_token"]
    assert payload["selected_questions"] == 2
    assert all("correct_answer" not in question for question in payload["questions"])
    assert all("explanation" not in question for question in payload["questions"])


def test_quiz_can_be_submitted_using_signed_option_order(client, app):
    quiz = client.get("/api/quiz/docker").get_json()
    answers = {}
    with app.app_context():
        from app.models import Question

        for public_question in quiz["questions"]:
            question = app.extensions["sqlalchemy"].session.get(
                Question, public_question["id"]
            )
            correct_text = question.options[question.correct_answer]
            answers[str(question.id)] = public_question["options"].index(correct_text)

    response = client.post(
        "/api/quiz/submit",
        json={"quiz_token": quiz["quiz_token"], "answers": answers},
    )
    assert response.status_code == 200
    result = response.get_json()
    assert result["score"] == 100.0
    assert result["correct"] == 2
    assert result["incorrect"] == result["unanswered"] == 0
    assert [detail["id"] for detail in result["details"]] == [q["id"] for q in quiz["questions"]]
    for detail in result["details"]:
        assert detail["status"] == "correct"
        assert detail["correct_option"] == detail["selected_option"] == answers[str(detail["id"])]


@pytest.mark.parametrize("invalid_selection", [None, -1, 4, True, 1.5])
def test_quiz_review_distinguishes_wrong_and_unanswered(client, app, invalid_selection):
    quiz = client.get("/api/quiz/docker").get_json()
    wrong, unanswered = quiz["questions"]
    from app.models import Question

    with app.app_context():
        session = app.extensions["sqlalchemy"].session
        expected = []
        for question in quiz["questions"]:
            stored = session.get(Question, question["id"])
            correct_option = question["options"].index(stored.options[stored.correct_answer])
            expected.append((correct_option, stored.explanation))
    wrong_option = (expected[0][0] + 1) % len(wrong["options"])
    answers = {str(wrong["id"]): wrong_option}
    if invalid_selection is not None:
        answers[str(unanswered["id"])] = invalid_selection

    response = client.post("/api/quiz/submit", json={"quiz_token": quiz["quiz_token"], "answers": answers})
    assert response.status_code == 200
    result = response.get_json()
    assert result["score"] == result["correct"] == 0
    assert result["answered"] == result["incorrect"] == result["unanswered"] == 1
    assert result["total"] == 2
    for detail, question, (correct_option, explanation) in zip(result["details"], quiz["questions"], expected):
        assert detail["id"] == question["id"]
        assert detail["correct_option"] == correct_option
        assert detail["explanation"] == explanation
    assert result["details"][0]["status"] == "incorrect"
    assert result["details"][0]["selected_option"] == wrong_option
    assert result["details"][1]["status"] == "unanswered"
    assert result["details"][1]["selected_option"] is None


def test_tampered_quiz_token_is_rejected(client):
    quiz = client.get("/api/quiz/docker").get_json()
    response = client.post(
        "/api/quiz/submit",
        json={"quiz_token": quiz["quiz_token"] + "tampered", "answers": {}},
    )
    assert response.status_code == 400


def test_quiz_skips_question_edited_after_attempt_started(client, app):
    from datetime import timedelta

    from app.models import Question

    quiz = client.get("/api/quiz/docker").get_json()
    edited, unchanged = quiz["questions"]
    with app.app_context():
        session = app.extensions["sqlalchemy"].session
        question = session.get(Question, edited["id"])
        question.options = ["A", "B", "C", "D"]
        question.updated_at += timedelta(seconds=1)
        session.commit()

    response = client.post("/api/quiz/submit", json={"quiz_token": quiz["quiz_token"], "answers": {}})
    assert response.status_code == 200
    result = response.get_json()
    assert result["total"] == result["unanswered"] == 1
    assert [detail["id"] for detail in result["details"]] == [unchanged["id"]]


def test_health_checks_database(client):
    response = client.get("/api/health")
    assert response.status_code == 200
    assert response.get_json()["database"] == "connected"
