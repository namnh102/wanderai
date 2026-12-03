import { extractPromptBudgetVnd } from './trips.service';

describe('WANDY-BE-02 Unicode-safe Vietnamese Budget Parser', () => {
  it('preserves initial trip budget (returns undefined) for party & child height phrases', () => {
    expect(extractPromptBudgetVnd('2 người lớn + 1 trẻ em')).toBeUndefined();
    expect(extractPromptBudgetVnd('bé cao 1m2')).toBeUndefined();
    expect(
      extractPromptBudgetVnd('2 người lớn + 1 trẻ em, bé cao 1m2'),
    ).toBeUndefined();
    expect(
      extractPromptBudgetVnd(
        'Lập lịch 1 buổi chiều từ 14:00 đến 17:30 đi Cáp treo Nữ Hoàng Sunworld cho 2 người lớn và 1 trẻ em cao 1m2.',
      ),
    ).toBeUndefined();
    expect(
      extractPromptBudgetVnd('2 nguoi lon + 1 tre em cao 1m2'),
    ).toBeUndefined();
    expect(extractPromptBudgetVnd('vé 40.000đ/lượt')).toBeUndefined();
  });

  it('extracts explicit budget overrides for "ngân sách 1 tr", "ngân sách 1 triệu", and variants', () => {
    expect(extractPromptBudgetVnd('ngân sách 1 tr')).toBe(1_000_000);
    expect(extractPromptBudgetVnd('ngân sách 1 triệu')).toBe(1_000_000);
    expect(
      extractPromptBudgetVnd(
        '2 người lớn + 1 trẻ em, bé cao 1m2, ngân sách 1 tr',
      ),
    ).toBe(1_000_000);
    expect(
      extractPromptBudgetVnd(
        '2 người lớn + 1 trẻ em, bé cao 1m2, ngân sách 1 triệu',
      ),
    ).toBe(1_000_000);
    expect(extractPromptBudgetVnd('ngân sách 1,5 triệu')).toBe(1_500_000);
    expect(extractPromptBudgetVnd('ngân sách 1tr5')).toBe(1_500_000);
    expect(extractPromptBudgetVnd('ngân sách 3.000.000đ')).toBe(3_000_000);
    expect(extractPromptBudgetVnd('chi phí 500k')).toBe(500_000);
  });
});
