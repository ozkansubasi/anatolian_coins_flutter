"""Pydantic models for recognition API"""

from datetime import datetime
from typing import List, Optional, Dict, Any
from pydantic import BaseModel, Field


class CoinMatch(BaseModel):
    """Single coin match result"""
    rank: int = Field(..., description="Match ranking (1-based)")
    article_id: int = Field(..., description="NumisTR article ID")
    title: str = Field(..., description="Coin title")
    # AI10 (2026-10-16): title with the leading authority replaced by its display name (TR / EN)
    title_tr: Optional[str] = Field(None, description="Display title, Turkish authority name")
    title_en: Optional[str] = Field(None, description="Display title, English authority name")
    confidence: float = Field(..., ge=0.0, le=1.0, description="Overall confidence score")
    visual_score: float = Field(..., ge=0.0, le=1.0, description="Visual similarity score")
    ocr_score: Optional[float] = Field(None, ge=0.0, le=1.0, description="OCR match score")
    obverse_score: Optional[float] = Field(None, ge=0.0, le=1.0, description="Obverse-side visual score")
    reverse_score: Optional[float] = Field(None, ge=0.0, le=1.0, description="Reverse-side visual score")
    image_type: Optional[str] = Field(None, description="Matched image side/type")
    # Faz D / AI4 (2026-09-29)
    verified: Optional[bool] = Field(None, description="Local-feature (SIFT/RANSAC) verification passed: same coin/die")
    inliers_obverse: Optional[int] = Field(None, description="Geometric inliers, obverse photo")
    inliers_reverse: Optional[int] = Field(None, description="Geometric inliers, reverse photo")
    basis: Optional[str] = Field(None, description="Photo carrying the candidate: both | obverse | reverse")
    tied_with: Optional[List[int]] = Field(None, description="Article IDs this match is indistinguishable from (identical photograph)")
    # ADR-012 (2026-11): what tells this candidate apart from the other returned candidates
    distinguish: Optional[Dict[str, Any]] = Field(
        None, description="ADR-012: {group, same_as [article_id], fields [{key, class mark|legend|description|authority|"
                          "material|denomination|mint|date, info?, value?, value_tr?, uri?, text_tr?, text_en?, "
                          "highlight_tr?, highlight_en? [[start, end]], state? none|unknown}], attribution? (ODbL, show it)} - only the fields that differ "
                          "between the returned candidates; the same group = our data cannot tell them apart")
    distance: Optional[float] = Field(None, description="FAISS L2 distance")

    # Coin metadata
    region: Optional[str] = Field(None, description="Geographic region")
    mint_name: Optional[str] = Field(None, description="Mint name")
    authority_name: Optional[str] = Field(None, description="Authority name")
    material: Optional[str] = Field(None, description="Material (metal)")
    date_from: Optional[int] = Field(None, description="Dating start year")
    date_to: Optional[int] = Field(None, description="Dating end year")

    class Config:
        json_schema_extra = {
            "example": {
                "rank": 1,
                "article_id": 12345,
                "title": "Antoninus Pius AE26",
                "confidence": 0.89,
                "visual_score": 0.92,
                "ocr_score": 0.75,
                "distance": 45.2,
                "region": "Lydia",
                "mint_name": "Sardis",
                "authority_name": "Antoninus Pius",
                "material": "AE",
                "date_from": 138,
                "date_to": 161
            }
        }


class RecognitionResponse(BaseModel):
    """Recognition API response"""
    matches: List[CoinMatch] = Field(..., description="Top matching coins")
    confidence: float = Field(..., ge=0.0, le=1.0, description="Top match confidence")
    method: str = Field(..., description="Recognition method used (primary/automl/hybrid)")
    processing_time_ms: int = Field(..., description="Processing time in milliseconds")
    ocr_extracted: Optional[Dict[str, Any]] = Field(None, description="Extracted OCR text")
    ambiguous: bool = Field(False, description="Top candidates are indistinguishable (same photograph on several catalog records)")
    tie_size: int = Field(0, description="Number of tied top candidates (0 when not ambiguous)")
    tied_articles: List[int] = Field(default_factory=list, description="Article IDs in the tied top group")
    # Faz D / AI4 (2026-09-29)
    verified: bool = Field(False, description="The top match passed local-feature verification")
    near_matches: List[CoinMatch] = Field(default_factory=list,
                                          description="AI4: closest candidates when no match reached MIN_CONF "
                                                      "(never mixed into `matches`)")
    # Hedef 2 (2026-10-09)
    identification: Optional[Dict[str, Any]] = Field(
        None, description="What the photo still tells: level type|ruler|dynasty|mint|date|null, basis (photo carrying "
                          "it), ruler {name, share, reign_tr, reign_en, note_tr, note_en}, ruler_alternatives, dynasty {id, name_tr, "
                          "name_en, share, note_tr, note_en}, mint {name, share}, date {estimate, from, to}, reverse "
                          "{status verified|unverified|not_sent, candidates [{article_id, title, score}]}")
    # AI12 / ADR-009 (2026-10-15)
    modern_coin: Optional[Dict[str, Any]] = Field(
        None, description="no_match_reason=modern_coin: the photo is a modern Turkish coin (legend OCR) - {country, unit "
                          "lira|kurus|null, denomination|null, year|null}; information only, no authenticity or value claim")
    # AI17 / ADR-014 (2026-12-06)
    world_coin: Optional[Dict[str, Any]] = Field(
        None, description="A modern coin of another country (legend OCR) - {level named|possible, country ISO-2|null, "
                          "family euro|dollar_cent|british_crown|null, unit|null, denomination|null, year|null}. "
                          "named: country or currency family read from the legend; the answer is then no_match with "
                          "no_match_reason=out_of_catalog and no candidates. possible: only a bare year was read twice; "
                          "the rest of the answer is unchanged. Information only, no authenticity or value claim")
    # Roma başvuru (2026-12-04): the service has returned this since 82f395f, but without a schema field FastAPI dropped it
    reference_matches: List[Dict[str, Any]] = Field(
        default_factory=list,
        description="out_of_catalog answers the reference set fits: nearest types OUTSIDE the catalogue (Rome-mint RIC "
                    "types, source OCRE) - [{ref, title, authority, denomination, material, date_from, date_to, "
                    "portrait_tr, portrait_en, confidence, url, rank}]; not catalogue records, no images; [] otherwise")
    no_match: bool = Field(False, description="True when no confident match was found")
    no_match_reason: Optional[str] = Field(None, description="no_coin_detected | low_detail_surface | below_confidence | ambiguous_match | modern_coin | out_of_catalog | service_unavailable")
    quality: Optional[Dict[str, Any]] = Field(None, description="Per-side input quality metrics")
    timestamp: datetime = Field(default_factory=datetime.utcnow, description="Response timestamp")

    class Config:
        json_schema_extra = {
            "example": {
                "matches": [
                    {
                        "rank": 1,
                        "article_id": 12345,
                        "title": "Antoninus Pius AE26",
                        "confidence": 0.89,
                        "visual_score": 0.92,
                        "ocr_score": 0.75,
                        "region": "Lydia",
                        "mint_name": "Sardis"
                    }
                ],
                "confidence": 0.89,
                "method": "primary",
                "processing_time_ms": 342,
                "ocr_extracted": {"obverse": ["ANTONINVS", "AVG"], "reverse": ["CONCORDIA"]},
                "timestamp": "2025-10-19T12:34:56.789Z"
            }
        }


class HealthResponse(BaseModel):
    """Health check response"""
    status: str = Field(..., description="Service status (healthy/degraded/unhealthy)")
    model_loaded: bool = Field(..., description="Whether ML model is loaded")
    index_loaded: bool = Field(..., description="Whether FAISS index is loaded")
    timestamp: datetime = Field(default_factory=datetime.utcnow, description="Check timestamp")

    class Config:
        json_schema_extra = {
            "example": {
                "status": "healthy",
                "model_loaded": True,
                "index_loaded": True,
                "timestamp": "2025-10-19T12:34:56.789Z"
            }
        }
