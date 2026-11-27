<?php

use App\Models\Contract;
use App\Models\DailyWork;
use App\Models\User;
use App\Models\WorkType;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

it('keeps contract searches through pagination and allows clearing the search', function () {
    $user = User::factory()->create();

    for ($index = 1; $index <= 25; $index++) {
        Contract::create([
            'contract_number' => "MATCH-{$index}",
            'contract_name' => "PaginationMatch {$index}",
            'supervisor_name' => 'Supervisor',
            'executing_company' => 'Company',
            'assignment_date' => '2025-01-01',
        ]);
    }

    Contract::create([
        'contract_number' => 'OTHER-1',
        'contract_name' => 'PaginationOther',
        'supervisor_name' => 'Supervisor',
        'executing_company' => 'Company',
        'assignment_date' => '2025-01-01',
    ]);

    $response = $this->actingAs($user)
        ->get(route('contracts.index', ['search' => 'PaginationMatch']));

    $response->assertOk()->assertViewHas('contracts');
    $contracts = $response['contracts'];

    expect($contracts->total())->toBe(25);

    $nextPageUrl = $contracts->nextPageUrl();
    $specificPageUrl = $contracts->url(3);
    expect($nextPageUrl)->toContain('search=PaginationMatch')->toContain('page=2');
    expect($specificPageUrl)->toContain('search=PaginationMatch')->toContain('page=3');

    $secondPage = $this->get($nextPageUrl);
    $secondPage->assertOk()->assertSee('PaginationMatch')->assertDontSee('PaginationOther');
    expect($secondPage['contracts']->total())->toBe(25);

    $previousPageUrl = $secondPage['contracts']->previousPageUrl();
    expect($previousPageUrl)->toContain('search=PaginationMatch')->toContain('page=1');

    $this->get($previousPageUrl)
        ->assertOk()
        ->assertSee('PaginationMatch')
        ->assertDontSee('PaginationOther');

    $this->get($specificPageUrl)
        ->assertOk()
        ->assertSee('PaginationMatch')
        ->assertDontSee('PaginationOther')
        ->assertViewHas('contracts', fn ($paginator) => $paginator->total() === 25);

    $this->get(route('contracts.index', ['search' => '']))
        ->assertOk()
        ->assertViewHas('contracts', fn ($paginator) => $paginator->total() === 26);

    $unfilteredPage = $this->get(route('contracts.index'));
    $unfilteredPage->assertOk();
    expect($unfilteredPage['contracts']->total())->toBe(26)
        ->and($unfilteredPage['contracts']->nextPageUrl())->toContain('page=2');

    $this->get($unfilteredPage['contracts']->nextPageUrl())
        ->assertOk()
        ->assertViewHas('contracts', fn ($paginator) => $paginator->total() === 26);
});

it('preserves all daily work and report filters through pagination', function (string $routeName) {
    $user = User::factory()->create();
    $contract = Contract::create([
        'contract_number' => 'FILTER-1',
        'contract_name' => 'Filtered Contract',
        'supervisor_name' => 'Supervisor',
        'executing_company' => 'Company',
        'assignment_date' => '2025-01-01',
    ]);
    $workType = WorkType::create([
        'name' => 'PaginationFilteredWork',
        'unit' => 'm',
        'is_active' => true,
    ]);

    for ($index = 1; $index <= 31; $index++) {
        DailyWork::create([
            'contract_id' => $contract->id,
            'work_type_id' => $workType->id,
            'work_date' => (new DateTimeImmutable('2025-04-01'))
                ->modify('+'.($index - 1).' days')
                ->format('Y-m-d'),
            'work_type' => $workType->name,
            'unit' => $workType->unit,
            'daily_quantity' => 1,
        ]);
    }

    DailyWork::create([
        'contract_id' => $contract->id,
        'work_type_id' => $workType->id,
        'work_date' => '2025-06-01',
        'work_type' => $workType->name,
        'unit' => $workType->unit,
        'daily_quantity' => 1,
    ]);

    $filters = [
        'contract_id' => (string) $contract->id,
        'work_type' => $workType->name,
        'start_date' => '2025-04-01',
        'end_date' => '2025-05-31',
    ];

    $response = $this->actingAs($user)
        ->get(route($routeName, $filters));

    $response->assertOk()->assertViewHas('dailyWorks');
    $dailyWorks = $response['dailyWorks'];

    expect($dailyWorks->total())->toBe(31);

    $nextPageUrl = $dailyWorks->nextPageUrl();
    $specificPageUrl = $dailyWorks->url(3);
    foreach ([$nextPageUrl, $specificPageUrl] as $pageUrl) {
        expect($pageUrl)
            ->toContain('contract_id='.$contract->id)
            ->toContain('work_type='.$workType->name)
            ->toContain('start_date=2025-04-01')
            ->toContain('end_date=2025-05-31');
    }
    expect($nextPageUrl)->toContain('page=2');
    expect($specificPageUrl)->toContain('page=3');

    $secondPage = $this->get($nextPageUrl);
    $secondPage->assertOk();
    expect($secondPage['dailyWorks']->total())->toBe(31)
        ->and($secondPage['dailyWorks']->count())->toBe(15);

    $previousPageUrl = $secondPage['dailyWorks']->previousPageUrl();
    expect($previousPageUrl)
        ->toContain('contract_id='.$contract->id)
        ->toContain('work_type='.$workType->name)
        ->toContain('start_date=2025-04-01')
        ->toContain('end_date=2025-05-31')
        ->toContain('page=1');

    $this->get($previousPageUrl)
        ->assertOk()
        ->assertViewHas('dailyWorks', fn ($paginator) => $paginator->total() === 31);

    $this->get($specificPageUrl)
        ->assertOk()
        ->assertViewHas('dailyWorks', fn ($paginator) => $paginator->total() === 31 && $paginator->count() === 1);
})->with([
    'daily work list' => ['daily-works.index'],
    'report list' => ['reports.index'],
]);
