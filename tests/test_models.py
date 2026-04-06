"""Tests for Pydantic domain models."""

import datetime as dt

from backend.models.graph import Event, Memory, Person, Photo, Reminder


class TestPerson:
    def test_valid(self):
        p = Person(id="ahmad", name="Ahmad", relationship="grandson")
        assert p.date_of_birth is None
        assert p.description is None

    def test_all_fields(self):
        p = Person(
            id="ahmad",
            name="Ahmad",
            relationship="grandson",
            date_of_birth=dt.date(1995, 3, 15),
            description="Tall, brown eyes",
            notes="Visits every Friday",
        )
        assert p.date_of_birth == dt.date(1995, 3, 15)

    def test_roundtrip_json(self):
        p = Person(id="ahmad", name="Ahmad", relationship="grandson")
        restored = Person.model_validate_json(p.model_dump_json())
        assert restored == p


class TestPhoto:
    def test_valid(self):
        ph = Photo(id="ph1", person_id="ahmad", file_path="photos/ahmad/1.jpg", label="Young Ahmad")
        assert ph.age_era is None

    def test_with_age_era(self):
        ph = Photo(
            id="ph1",
            person_id="ahmad",
            file_path="photos/ahmad/1.jpg",
            label="Ahmad age 5",
            age_era="child",
            date_taken=dt.date(2000, 6, 1),
        )
        assert ph.age_era == "child"


class TestMemory:
    def test_valid(self):
        m = Memory(id="m1", title="Park visits", description="Every Friday", people_ids=["ahmad"])
        assert len(m.people_ids) == 1

    def test_empty_people(self):
        m = Memory(id="m1", title="Solo walk", description="Morning walk routine")
        assert m.people_ids == []


class TestEvent:
    def test_valid(self):
        e = Event(
            id="e1",
            title="Doctor checkup",
            event_date=dt.datetime(2026, 4, 10, 15, 0),
            person_id="dr_sarah",
            event_type="appointment",
        )
        assert e.event_type == "appointment"


class TestReminder:
    def test_valid(self):
        r = Reminder(
            id="r1", title="Keys", content="Keys are on the kitchen counter", category="keys"
        )
        assert r.person_id is None
        assert r.created_at is not None
